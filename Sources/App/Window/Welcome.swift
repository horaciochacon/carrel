import AppKit
import Design
import SwiftUI

/// The first launch: where the papers are to live. Nothing is made on disk before the user agrees.
struct Welcome: View {
    /// Where the user finds it. They may choose another before anything is made.
    static var suggestedLibrary: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Documents/Carrel", directoryHint: .isDirectory)
    }

    let suggestion: URL
    /// The user agreed to this folder. It gives what went wrong, if anything.
    let agree: (URL) async -> String?
    let chooseOther: () async -> URL?
    @State var problem: String?
    @State private var isWorking = false

    var body: some View {
        VStack(spacing: 0) {
            Text("Where should your papers live?").type(.title).foregroundStyle(Color.theme(Theme.ink)).padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            Text(
                "Carrel keeps every paper, highlight and thought as plain files in one folder. If that folder is in an Obsidian vault, your notes open there too."
            )
            .type(.ui).foregroundStyle(Color.theme(Theme.soft)).frame(width: 400)
            HStack(spacing: 9) {
                Image(systemName: "folder").foregroundStyle(Color.theme(Theme.soft)).accessibilityHidden(true)
                Text((suggestion.path as NSString).abbreviatingWithTildeInPath).type(.ui).foregroundStyle(Color.theme(Theme.ink))
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.theme(Theme.hover), in: RoundedRectangle(cornerRadius: Metrics.corner))
            .padding(.vertical, 24)
            HStack(spacing: 10) {
                Button("Choose Another…") { Task { if let folder = await chooseOther() { await use(folder) } } }
                Button("Use This Folder") { Task { await use(suggestion) } }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large).disabled(isWorking)
            if let problem { Warning(problem).frame(width: 400).padding(.top, 20) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.theme(Theme.card))
    }

    private func use(_ folder: URL) async {
        isWorking = true
        problem = await agree(folder)
        isWorking = false
    }
}
