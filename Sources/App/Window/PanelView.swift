import Design
import Kit
import SwiftUI

/// The right panel: every section that features have registered, for the paper on show.
struct PanelView: View {
    let workspace: Workspace

    var body: some View {
        Group {
            if let paper = workspace.shownPaper {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(workspace.registry.panels, id: \.id) { $0.view(paper, workspace) }
                        }
                        .padding(EdgeInsets(top: 18 - Metrics.topBar, leading: 20, bottom: 40, trailing: 20))
                    }
                    // The Mac blurs the top of whatever scrolls under a title bar, which here is
                    // empty and would take the paper's title away. So the scroll view begins below
                    // the title bar, and what is in it is drawn above its edge.
                    .scrollClipDisabled()
                    .padding(.top, Metrics.topBar)
                    .environment(\.panelScroll, scroll)
                }
                // Another paper, or another PDF, starts at the top. Scrolling the same list there
                // instead is a little faster, but it can come after a box has opened, and the list
                // then drops the row the user is writing in.
                .id([paper.id, workspace.shown?.part])
            } else {
                Text("The details, highlights and thoughts of the paper you read show here.")
                    .type(.ui).foregroundStyle(Color.theme(Theme.soft)).multilineTextAlignment(.center)
                    .padding(.horizontal, 36).frame(maxHeight: .infinity)
            }
        }
        // It keeps its width while the panel slides.
        .frame(width: Metrics.panelWidth - 1).frame(maxHeight: .infinity)
    }
}
