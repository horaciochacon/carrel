import AppKit
import Design
import Kit
import Library
import SwiftUI

/// What the paper is: title, authors, journal, year and citation key.
struct PaperHeader: View {
    let paper: Paper
    let summary: Catalogue.Summary?
    let workspace: Workspace
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(workspace.catalogue.title(paper.id)).type(.title).foregroundStyle(Color.theme(Theme.ink)).padding(.bottom, 7)
                .accessibilityAddTraits(.isHeader)
            if !byline.isEmpty { Text(byline).type(.ui).foregroundStyle(Color.theme(Theme.soft)).padding(.bottom, 4) }
            key
            if !paper.problems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(paper.problems, id: \.self) { Warning($0) }
                    if let title = Self.remedy(for: paper.note) {
                        QuietButton(title, colour: Theme.link) { Task { await Self.mend(paper, in: workspace) } }
                            .padding(.leading, 12)
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.theme(Theme.hover), in: RoundedRectangle(cornerRadius: Metrics.corner))
                .padding(.top, 14)
            }
        }
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What one click can do about a note that is not in its place.
    static func remedy(for place: NotePlace) -> String? {
        switch place {
        case .elsewhere(let names) where names.count == 1: "Give the Note Its Name Back"
        case .missing: "Start a New Note"
        case .there, .away, .elsewhere: nil
        }
    }

    static func mend(_ paper: Paper, in workspace: Workspace) async {
        do {
            if paper.note == .missing {
                try await workspace.store.startNote(in: paper.id)
            } else {
                try await workspace.store.takeNoteBack(in: paper.id)
            }
        } catch { workspace.notice = error.localizedDescription }
    }

    private var key: some View {
        Button {
            NSPasteboard.general.setText("@\(paper.id)")
            isCopied = true
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                isCopied = false
            }
        } label: {
            HStack(spacing: 6) {
                Text("@\(paper.id)").type(.mono).foregroundStyle(Color.theme(Theme.link)).lineLimit(1)
                if isCopied { Text("Copied").type(.small).foregroundStyle(Color.theme(Theme.soft)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy the citation key")
        .accessibilityLabel("Copy the citation key \(paper.id)")
    }

    /// "Xu, Kohler, Lenton. PNAS, 2020"
    private var byline: String {
        let journal = journal
        let authors = (summary?.authors ?? []).joined(separator: ", ")
        let printed = [journal, summary?.year.map(String.init)].compactMap(\.self).joined(separator: ", ")
        return [authors, printed].filter { !$0.isEmpty }.joined(separator: journal == nil ? ", " : ". ")
    }

    private var journal: String? {
        let field = ["journaltitle", "journal", "booktitle", "publisher", "institution"].first { paper.reference.fields[$0] != nil }
        let words = field.map(paper.reference.plain) ?? ""
        return words.isEmpty ? nil : words
    }
}
