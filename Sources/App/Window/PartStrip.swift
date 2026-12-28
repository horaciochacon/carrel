import Design
import Kit
import Library
import SwiftUI

/// Under the tabs: which PDF of the paper is on show, and the page.
struct PartStrip: View {
    let workspace: Workspace

    var body: some View {
        HStack(spacing: 12) {
            if let paper = workspace.shownPaper {
                if paper.parts.count > 1 {
                    PartSegments(workspace: workspace, parts: paper.parts)
                        .layoutPriority(1)
                        .accessibilityElement(children: .contain).accessibilityLabel("PDFs of this paper")
                } else {
                    QuietButton("Add a PDF, such as an appendix") { workspace.run("add-pdf") }
                        .padding(.leading, -8)
                }
                Spacer(minLength: 0)
                if let note = Shell.of(workspace).fetch.notes[paper.id] { FetchNote(workspace: workspace, key: paper.id, note: note) }
                if let part = workspace.shownPart {
                    PageNumber(workspace: workspace, part: part, file: workspace.store.url(of: part, in: paper.id))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity).frame(height: Metrics.strip)
        .background(Color.theme(Theme.card))
        .overlay(alignment: .bottom) { Color.theme(Theme.line).frame(height: 1) }
    }
}

/// Can be pushed sideways where a paper has more appendices than there is room for.
private struct PartSegments: View {
    let workspace: Workspace
    let parts: [PDFPart]

    var body: some View {
        let chosen = workspace.shown?.part
        let segments = Segments(parts.map { .init(id: $0.id, label: $0.label) }, chosen: chosen) { workspace.current?.part = $0 }
            .fixedSize()
        ViewThatFits(in: .horizontal) {
            segments
            ScrollViewReader { reader in
                ScrollView(.horizontal) { segments }
                    .scrollIndicators(.never)
                    .onChange(of: chosen, initial: true) { if let chosen { reader.scrollTo(chosen) } }
            }
        }
    }
}

/// How it goes with the PDFs that are being fetched, and what did not come.
private struct FetchNote: View {
    let workspace: Workspace
    let key: String
    let note: PaperFetch.Note

    var body: some View {
        HStack(spacing: 2) {
            Text(note.text).type(.small).foregroundStyle(Color.theme(Theme.soft)).lineLimit(1).truncationMode(.tail).help(note.text)
            if let next = note.next { QuietButton(next.title, colour: Theme.soft) { next.run(key, in: workspace) }.fixedSize() }
        }
    }
}

/// On its own, since it is all that changes while the user scrolls.
private struct PageNumber: View {
    let workspace: Workspace
    let part: PDFPart
    let file: URL

    var body: some View {
        let counts = Shell.of(workspace).pageCounts
        let page = (workspace.current?.positions[part.id]?.page ?? 0) + 1
        let count = counts.count(of: file)
        let shown = min(page, count ?? page)
        Text(count.map { "\(shown) / \($0)" } ?? "\(shown)").type(.ui).monospacedDigit()
            .foregroundStyle(Color.theme(Theme.soft)).fixedSize()
            .accessibilityLabel(count.map { "Page \(shown) of \($0)" } ?? "Page \(shown)")
    }
}
