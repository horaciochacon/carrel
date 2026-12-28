import Design
import Kit
import Library
import SwiftUI

/// Chooses a paper's tags. Typing narrows them, and Return takes the marked one; with nothing typed,
/// Return saves.
@MainActor @Observable final class TagsForm: Form {
    enum Stop { static let tags = "tags", find = "find" }

    struct Item: Hashable {
        let tag: Tag
        /// No paper has it yet, and the settings do not name it.
        var isNew = false
    }

    private let key: String
    private let kinds: [TagKind]
    private var offered: [Tag]
    private let was: [String: [String]]
    private(set) var chosen: [String: [String]]
    /// nil while the user has not gone to any.
    private(set) var row: Int?
    var text = "" { didSet { if text != oldValue { (row, problem) = (nil, nil) } } }

    init(of key: String, in workspace: Workspace) {
        self.key = key
        kinds = workspace.configuration.tags
        offered = Tag.offered(in: workspace)
        let paper = workspace.catalogue.paper(key)
        let was = Dictionary(uniqueKeysWithValues: workspace.configuration.tags.map { ($0.name, paper?.properties[$0.name]?.values ?? []) })
        (self.was, chosen) = (was, was)
        super.init("Tags", in: workspace)
        begin()
    }

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }

    /// Those that fit what is typed, by classification.
    var items: [Item] {
        let typed = typed
        let words = SearchText.fold(typed)
        let found = offered.filter { typed.isEmpty || SearchText.fold($0.value).firstRange(of: words) != nil }.map { Item(tag: $0) }
        guard TagKind.isUsable(typed) else { return found }
        return kinds.flatMap { kind in
            let own = found.filter { $0.tag.kind.name == kind.name }
            // Two that differ only in capitals would look like one.
            return own.contains { SearchText.fold($0.tag.value) == words }
                ? own : own + [Item(tag: Tag(kind: kind, value: typed), isNew: true)]
        }
    }

    /// The marked one. A new one is never marked by itself while another fits.
    var marked: Int { row.map { min($0, max(items.count - 1, 0)) } ?? items.firstIndex { !$0.isNew } ?? 0 }

    func isOn(_ tag: Tag) -> Bool { chosen[tag.kind.name]?.contains(tag.value) == true }

    override var stops: [Form.Stop] { [.keys(Stop.tags), .text(Stop.find)] }
    override var mainTitle: String { "Save" }
    override var content: AnyView { AnyView(TagsView(form: self, paper: workspace.catalogue.title(key))) }

    private var changes: [TagChange] {
        kinds.compactMap { kind in
            let (was, now) = (was[kind.name] ?? [], chosen[kind.name] ?? [])
            return was == now ? nil : TagChange(name: kind.name, was: was, now: now, isSingle: kind.isSingle)
        }
    }

    override var unfinished: String? {
        let names = changes.map { change in kinds.first { $0.name == change.name }?.title ?? change.name }
        let parts =
            (names.isEmpty ? [] : ["changes to " + names.map { "“\($0)”" }.joined(separator: ", ")])
            + (typed.isEmpty ? [] : ["the tag “\(typed)”"])
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    // MARK: Keys

    override func press(_ key: Key, at stop: String) {
        guard key.modifiers.isEmpty else { return }
        switch key.character {
        case " ": take(marked)
        case "l", "\u{F703}": mark(marked + 1)
        case "h", "\u{F702}": mark(marked - 1)
        case "j", "\u{F701}": step(1)
        case "k", "\u{F700}": step(-1)
        case "/": go(to: Stop.find)
        default: break
        }
    }

    override func arrow(_ offset: Int) -> Bool {
        mark(marked + offset)
        return true
    }

    private func mark(_ place: Int) {
        if items.indices.contains(place) { row = place }
    }

    /// To the same place in the next classification.
    private func step(_ offset: Int) {
        let items = items
        guard items.indices.contains(marked) else { return }
        let names = items.map(\.tag.kind.name), all = names.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        guard let now = all.firstIndex(of: names[marked]), all.indices.contains(now + offset),
            let start = names.firstIndex(of: names[marked]), let next = names.firstIndex(of: all[now + offset])
        else { return }
        mark(min(next + marked - start, names.lastIndex(of: all[now + offset]) ?? next))
    }

    override func enter() {
        guard !typed.isEmpty else { return super.enter() }
        let items = items
        guard items.indices.contains(marked) else { return }
        // Which classification a new tag is for, only the user knows.
        if items[marked].isNew, focus == Stop.find, kinds.count > 1, row == nil { return go(to: Stop.tags) }
        take(marked)
    }

    func take(_ place: Int) {
        let items = items
        guard !isWorking, items.indices.contains(place) else { return }
        let item = items[place], tag = item.tag, name = tag.kind.name
        if isOn(tag) {
            chosen[name]?.removeAll { $0 == tag.value }
        } else {
            chosen[name] = (tag.kind.isSingle ? [] : chosen[name] ?? []) + [tag.value]
        }
        if item.isNew {
            offered = kinds.flatMap { kind in offered.filter { $0.kind.name == kind.name } + (kind.name == name ? [tag] : []) }
        }
        if text.isEmpty { return row = place }
        text = ""
        empty(Stop.find)
        row = self.items.firstIndex { $0.tag == tag }
        if focus != Stop.find { go(to: Stop.find) }
    }

    override func submit() {
        guard typed.isEmpty else {
            problem = "“\(typed)” is not chosen yet. Click a tag or press Return, or empty the field."
            return go(to: Stop.find)
        }
        let changes = changes
        guard !changes.isEmpty else { return close() }
        work { [key, workspace] in try await workspace.store.setTags(changes, of: key) }
    }
}

private struct TagsView: View {
    let form: TagsForm
    let paper: String

    var body: some View {
        // Once for all of them, as each asks for the whole list.
        let items = form.items, marked = form.marked
        VStack(alignment: .leading, spacing: 12) {
            FormNote("“\(paper)”")
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(kinds(of: items)) { kind in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(kind.title).type(.small).foregroundStyle(Color.theme(Theme.soft))
                                Spacer()
                                if kind.isSingle { Text("one only").type(.small).foregroundStyle(Color.theme(Theme.faint)) }
                            }
                            Flow {
                                ForEach(Array(items.enumerated()).filter { $0.element.tag.kind.name == kind.name }, id: \.element) {
                                    place, item in
                                    button(item, at: place, isMarked: place == marked)
                                }
                            }
                        }
                    }
                }
                .padding(3).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true)
            FormField(form: form, stop: TagsForm.Stop.find, name: "Find or make a tag", hint: "Find or make a tag", text: form.text) {
                form.text = $0
            }
            FormNote(form.text.isEmpty ? "h j k l moves, Space chooses, / finds, Return saves" : "Return takes the marked tag")
        }
    }

    private func kinds(of items: [TagsForm.Item]) -> [TagKind] {
        items.reduce(into: []) { kinds, item in if kinds.last?.name != item.tag.kind.name { kinds.append(item.tag.kind) } }
    }

    private func button(_ item: TagsForm.Item, at place: Int, isMarked: Bool) -> some View {
        let isOn = form.isOn(item.tag), colour = item.tag.kind.chip
        return Button {
            form.take(place)
        } label: {
            HStack(spacing: 5) {
                if item.isNew { Image(systemName: "plus").font(.system(size: 9, weight: .semibold)) }
                Text(item.tag.value).type(.ui).lineLimit(1)
            }
            .foregroundStyle(Color.theme(isOn ? colour.words : Theme.ink))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Color.theme(isOn ? colour.ground : Theme.hover), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardRing(isMarked && (form.focus == TagsForm.Stop.tags || !form.text.isEmpty))
        .accessibilityLabel(item.isNew ? "Make \(item.tag.value)" : item.tag.value)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
