import Design
import Kit
import Library
import SwiftUI

/// The highlights of the PDF on show with the thoughts beside them.
struct HighlightList: View {
    let paper: Paper
    let workspace: Workspace
    @Environment(\.panelScroll) private var scroll
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        let thoughts = Thoughts.of(workspace)
        let highlights = HighlightKeys.highlights(of: paper, in: workspace)
        LazyVStack(alignment: .leading, spacing: 3) {
            heading(thoughts)
            ForEach(highlights) { highlight in
                HighlightRow(
                    paper: paper.id, highlight: highlight, isCurrent: workspace.currentHighlight == highlight.id, workspace: workspace,
                    thoughts: thoughts
                )
                .id(highlight.id)
            }
            if highlights.isEmpty { nothing(thoughts) }
        }
        .padding(.top, 26)
        // Both ask for the row and not only for the id: a highlight made a moment ago gets its row
        // only when the catalogue hears of it. A list that has just appeared does not slide.
        .onChange(of: highlights.first { $0.id == workspace.currentHighlight }?.id, initial: true) { old, id in
            bringIntoSight(id, isUrgent: old == id)
        }
        // The box can only be typed in once its row is there, so nothing slides here.
        .onChange(of: Wanted(id: highlights.first { $0.id == thoughts.writing?.highlight }?.id, calls: thoughts.callsForBox), initial: true)
        {
            bringIntoSight($1.id, isUrgent: true)
        }
    }

    /// The row to write in, and how often it was asked for.
    private struct Wanted: Equatable {
        let id: String?
        let calls: Int
    }

    private func heading(_ thoughts: Thoughts) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Highlights").type(.uiStrong).foregroundStyle(Color.theme(Theme.ink)).accessibilityAddTraits(.isHeader)
            Spacer()
            choice("All", isOn: !thoughts.showsOnlyThoughts) { thoughts.showsOnlyThoughts = false }
            choice("With thoughts", isOn: thoughts.showsOnlyThoughts) { thoughts.showsOnlyThoughts = true }
        }
        .padding(.bottom, 6)
    }

    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).type(isOn ? .uiStrong : .ui).foregroundStyle(Color.theme(isOn ? Theme.ink : Theme.faint))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func nothing(_ thoughts: Thoughts) -> some View {
        let hasSome = thoughts.showsOnlyThoughts && paper.highlights.contains { $0.part == workspace.shown?.part }
        let text =
            paper.parts.isEmpty
            ? "Highlights come once the paper has a PDF."
            : hasSome
                ? "No highlight here has a thought yet. Choose All to see the others."
                : "Nothing highlighted here yet. Select some text in the PDF and press 1 to 6 for a colour."
        return Text(text).type(.ui).foregroundStyle(Color.theme(Theme.soft)).fixedSize(horizontal: false, vertical: true)
    }

    private func bringIntoSight(_ id: String?, isUrgent: Bool) {
        guard let id else { return }
        if isUrgent || reducesMotion { scroll?.scrollTo(id) } else { withAnimation(.easeOut(duration: 0.15)) { scroll?.scrollTo(id) } }
    }
}

/// One highlight: the passage, and what the user thinks of it.
private struct HighlightRow: View {
    let paper: String
    let highlight: Highlight
    /// Not asked of the workspace here, or every row would be made again whenever another becomes the current one.
    let isCurrent: Bool
    let workspace: Workspace
    let thoughts: Thoughts
    @State private var isHovered = false

    /// The panel without its line, its margins and the coloured bar.
    private static let textWidth = Metrics.panelWidth - 1 - 40 - 13

    private var place: Thoughts.Place { Thoughts.Place(paper: paper, highlight: highlight.id) }

    /// The page it says is one of the earlier PDF.
    private var isLost: Bool { highlight.notFound == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            quote
            if isLost {
                Text("Not found in the new PDF").type(.small).foregroundStyle(Color.theme(Theme.warning)).padding(.leading, 13).padding(
                    .top, 3)
            }
            thought
            if thoughts.problem(at: place) != nil {
                // Why, and what to do, is said above the page, where it stays in sight.
                Warning("Not saved yet.").padding(.leading, 13).padding(.top, 8)
            } else if thoughts.holdsBoth(at: place) {
                remark(
                    "This thought was also changed outside Carrel. Both versions are kept, one under the other.",
                    button: "OK"
                ) { thoughts.dismissBoth(at: place) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isCurrent ? Color.theme(Theme.on) : isHovered ? Color.theme(Theme.hover) : .clear,
            in: RoundedRectangle(cornerRadius: Metrics.corner)
        )
        .keyboardRing(isCurrent && workspace.focus == .panel && thoughts.writing == nil)
        .padding(.horizontal, -10)
        .onHover { isHovered = $0 }
    }

    private var quote: some View {
        Button {
            workspace.open(paper, highlight: highlight.id)
        } label: {
            Text(TypeStyle.quote.fitted(words, width: Self.textWidth, lines: isCurrent ? 12 : 3)).type(.quote)
                .foregroundStyle(Color.theme(Theme.soft))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 13)
                .overlay(alignment: .leading) { Color.theme(Theme.mark(highlight.colour)).frame(width: 3) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isLost ? "Not found in the new PDF" : "Page \(highlight.page + 1)")
        .accessibilityLabel(
            "\(Theme.markName(highlight.colour)) highlight \(isLost ? "not found in the new PDF" : "on page \(highlight.page + 1)"): \(words)"
        )
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var words: String {
        if !highlight.text.isEmpty { return highlight.text }
        return isLost ? "Drawn area" : "Drawn area on page \(highlight.page + 1)"
    }

    @ViewBuilder private var thought: some View {
        let text = thoughts.text(at: place)
        if thoughts.writing == place {
            ThoughtEditor(place: place, thoughts: thoughts, text: text)
                // Another paper may have a highlight of the same id in this row.
                .id(place)
                // The ground reaches out around the words, which stay where they were.
                .background {
                    RoundedRectangle(cornerRadius: 5).fill(Color.theme(Theme.card))
                        .strokeBorder(Color.theme(Theme.link).opacity(0.7), lineWidth: 1)
                        .padding(EdgeInsets(top: -2, leading: -4, bottom: -4, trailing: -6))
                }
                .padding(.leading, 13).padding(.top, 5)
        } else if !text.isEmpty || isCurrent || isHovered {
            Button(action: write) {
                Text(text.isEmpty ? "Add a thought" : text).type(.thought)
                    .foregroundStyle(Color.theme(text.isEmpty ? Theme.soft : Theme.ink))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 13).padding(.top, 5)
            .accessibilityLabel(text.isEmpty ? "Add a thought" : "Your thought: \(text)")
            .accessibilityHint("Edits the thought")
        }
    }

    private func write() {
        // The box belongs to the current highlight, and the page goes along.
        if workspace.currentHighlight != highlight.id { HighlightKeys.of(workspace).choose(highlight.id) }
        thoughts.write(at: place)
    }

    private func remark(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Warning(text)
            Button(button, action: action).controlSize(.small)
        }
        .padding(.leading, 13).padding(.top, 8)
    }
}
