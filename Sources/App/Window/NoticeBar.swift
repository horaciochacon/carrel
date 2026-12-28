import AppKit
import Design
import Kit
import SwiftUI

/// What the user should know, until they dismiss it.
struct NoticeBar: View {
    let workspace: Workspace

    var body: some View {
        let texts = Self.others(in: workspace), news = Shell.of(workspace).news
        if !texts.isEmpty || news != nil || !workspace.unsaved.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(workspace.unsaved) { unsaved in
                        Warning("Not saved. \(unsaved.why)")
                        // Enough to know which it is. The rest is a Copy away, and the page needs the room.
                        Text("“\(unsaved.words)”").type(.small).foregroundStyle(Color.theme(Theme.soft))
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
                        HStack(spacing: 8) {
                            Button("Copy") { Shell.of(workspace).pasteboard.setText(unsaved.words) }
                            Button("Try Again", action: unsaved.tryAgain)
                            if unsaved.discard != nil { Button("Discard…") { Task { await workspace.discard(unsaved) } } }
                        }
                        .controlSize(.small).padding(.leading, 20).padding(.bottom, 4)
                    }
                    if let news { Message(news, isGood: true) }
                    // Enough to act on; the rest shows once these are seen to.
                    ForEach(texts.prefix(5), id: \.self) { Warning($0) }
                    if texts.count > 5 { Text("And \(texts.count - 5) more.").type(.small).foregroundStyle(Color.theme(Theme.soft)) }
                }
                Spacer(minLength: 0)
                // Words that are not saved cannot be waved away.
                if !texts.isEmpty || news != nil {
                    QuietButton("Dismiss", colour: Theme.soft) {
                        workspace.notice = nil
                        let shell = Shell.of(workspace)
                        shell.news = nil
                        shell.dismissed.formUnion(shell.problems)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Color.theme(Theme.hover))
            .overlay(alignment: .bottom) { Color.theme(Theme.line).frame(height: 1) }
        }
    }

    static func texts(in workspace: Workspace) -> [String] {
        workspace.unsaved.map(text(of:)) + (Shell.of(workspace).news.map { [$0] } ?? []) + others(in: workspace)
    }

    private static func text(of unsaved: Workspace.Unsaved) -> String { "Not saved: “\(unsaved.words)” \(unsaved.why)" }

    private static func others(in workspace: Workspace) -> [String] {
        (workspace.notice.map { [$0] } ?? []) + Shell.of(workspace).visibleProblems
    }
}
