import Foundation
import Library
import Support
import Testing

@testable import Kit

@MainActor @Test func tabsFollowAPaperToItsNewKey() async throws {
    let root = try SampleLibrary.make(papers: 1, highlightsEach: 0)
    defer { removeFolder(root) }
    let work = Workspace(store: LibraryStore(root: root))
    let place = ["main": PagePosition(page: 4, y: 3)]
    work.tabs = [
        WorkspaceTab(paper: "a"), WorkspaceTab(paper: "b", part: "main", positions: place), WorkspaceTab(view: "nodes", paper: "b"),
    ]
    work.current = work.tabs[1]
    work.currentHighlight = "h"
    work.follow("b", to: "c")
    #expect(work.tabs.map(\.paper) == ["a", "c", "c"] && work.tabs[1].positions == place)
    #expect(work.shown == .init(view: "reader", paper: "c", part: "main") && work.currentHighlight == "h")
    #expect(work.openPapers == ["a", "c", "c"])
    // One that is not on show changes nothing for the user.
    work.follow("a", to: "z")
    #expect(work.current?.paper == "c" && work.tabs[0].paper == "z")
    work.close(paper: "c")
    #expect(work.tabs.map(\.paper) == ["z"] && work.current?.paper == "z")
}
