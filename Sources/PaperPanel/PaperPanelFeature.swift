import Kit
import SwiftUI

/// The right panel's own sections: what the paper is, and its highlights with their thoughts.
@MainActor public enum PaperPanelFeature {
    public static let feature = Feature(
        commands: [
            Command(
                id: "write-thought", title: "Write a Thought", keys: ["i"], menu: "Highlight",
                isAvailable: { $0.currentHighlight != nil && $0.currentPaper != nil }
            ) { workspace, _ in Thoughts.of(workspace).write() },
            Command(
                id: "only-thoughts", title: "Show Only Highlights with Thoughts", menu: "Highlight",
                isAvailable: { $0.currentPaper != nil && !Thoughts.of($0).showsOnlyThoughts }
            ) { workspace, _ in Thoughts.of(workspace).showsOnlyThoughts = true },
            Command(
                id: "all-highlights", title: "Show All Highlights", menu: "Highlight",
                isAvailable: { $0.currentPaper != nil && Thoughts.of($0).showsOnlyThoughts }
            ) { workspace, _ in Thoughts.of(workspace).showsOnlyThoughts = false },
        ],
        // Room between them for sections that come later, such as connected papers.
        panels: [
            PanelSection(id: "paper", order: 0) { paper, workspace in
                AnyView(PaperHeader(paper: paper, summary: workspace.catalogue.summary(paper.id), workspace: workspace))
            },
            PanelSection(id: "highlights", order: 20) { paper, workspace in
                AnyView(HighlightList(paper: paper, workspace: workspace))
            },
        ],
        start: { workspace in _ = (Thoughts.of(workspace), HighlightKeys.of(workspace)) })
}
