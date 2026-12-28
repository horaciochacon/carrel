import Design
import Kit
import Library
import Observation
import SwiftUI

/// Which groups a paper is in.
@MainActor @Observable final class GroupsForm: Form {
    enum Stop { static let groups = "groups", new = "new" }

    private let key: String
    private let was: [String]
    let groups: [String]
    private(set) var chosen: Set<String>
    private(set) var row = 0
    var new = ""

    init(_ key: String, isNew: Bool, in workspace: Workspace) {
        self.key = key
        was = workspace.catalogue.paper(key)?.groups ?? []
        groups = CatalogueList.groups(in: workspace)
        chosen = Set(was)
        super.init("Groups", in: workspace)
        begin(at: isNew ? Stop.new : nil)
    }

    override var stops: [Form.Stop] { (groups.isEmpty ? [] : [.keys(Stop.groups)]) + [.text(Stop.new)] }
    override var mainTitle: String { "Save" }
    override var unfinished: String? {
        let named = new.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = groups.filter { chosen.contains($0) != was.contains($0) } + (named.isEmpty ? [] : [named])
        return changed.isEmpty ? nil : changed.map { "“\($0)”" }.joined(separator: ", ")
    }
    override var content: AnyView { AnyView(GroupsView(form: self, paper: workspace.catalogue.title(key))) }

    override func press(_ key: Key, at stop: String) {
        if key.isSpace { return toggle(row) }
        if key.isForward { row = min(row + 1, groups.count - 1) } else if key.isBack { row = max(row - 1, 0) }
    }

    func toggle(_ row: Int) {
        guard groups.indices.contains(row) else { return }
        self.row = row
        if chosen.remove(groups[row]) == nil { chosen.insert(groups[row]) }
    }

    override func submit() {
        var now = was.filter(chosen.contains) + groups.filter { chosen.contains($0) && !was.contains($0) }
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        if !new.isEmpty {
            // Two that differ only in capitals would look like one group in the list.
            let name = groups.first { $0.compare(new, options: .caseInsensitive) == .orderedSame } ?? new
            if !now.contains(name) { now.append(name) }
        }
        work { [key, was, workspace] in try await workspace.store.setGroups(now, was: was, of: key) }
    }
}

private struct GroupsView: View {
    let form: GroupsForm
    let paper: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FormNote("“\(paper)”")
            if !form.groups.isEmpty { list }
            FormRow(name: "New group") {
                FormField(form: form, stop: GroupsForm.Stop.new, name: "New group", text: form.new) { form.new = $0 }
            }
        }
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(form.groups.enumerated()), id: \.offset) { row, group in
                        let isOn = form.chosen.contains(group)
                        Button {
                            form.go(to: GroupsForm.Stop.groups)
                            form.toggle(row)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isOn ? "checkmark.square.fill" : "square").font(.system(size: 14))
                                    .foregroundStyle(Color.theme(isOn ? Theme.link : Theme.faint)).accessibilityHidden(true)
                                Text(group).type(.ui).foregroundStyle(Color.theme(Theme.ink)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(
                                form.focus == GroupsForm.Stop.groups && form.row == row ? Color.theme(Theme.on) : .clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .id(row)
                    }
                }
                .padding(3)
            }
            .frame(height: min(CGFloat(form.groups.count) * 30 + 6, 216))
            .background { RoundedRectangle(cornerRadius: Metrics.corner).strokeBorder(Color.theme(Theme.line)) }
            .keyboardRing(form.focus == GroupsForm.Stop.groups)
            .onChange(of: form.row) { scroll.scrollTo(form.row) }
        }
    }
}
