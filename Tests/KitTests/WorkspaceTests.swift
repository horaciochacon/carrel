import AppKit
import Library
import Support
import SwiftUI
import Testing

@testable import Kit

/// A workspace over a small made-up library, whose folder is gone at the end of the test.
@MainActor private final class Room {
    let root: URL
    let work: Workspace
    /// Keys of its papers, by the sample's number.
    let keys: [String]

    init(papers: Int = 3, features: [Feature] = []) async throws {
        root = try SampleLibrary.make(papers: papers, highlightsEach: 6)
        keys = (0..<papers).map { SampleLibrary.paper($0, highlights: 0).id }
        work = Workspace(store: LibraryStore(root: root) { try FileManager.default.removeItem(at: $0) }, features: [reading] + features)
        // As the app does at its first launch, when nothing has been kept yet.
        await work.restore(from: Data())
    }

    /// Another workspace on the same files, as after the app was closed.
    func reopened(features: [Feature] = []) -> Workspace {
        Workspace(store: LibraryStore(root: root), features: [reading] + features)
    }

    /// A second PDF, so that there is something to switch to.
    func addAppendix(to key: String) async throws {
        let file = root.appending(path: "appendix source.pdf")
        try SamplePDF.make { _ in "More" }.write(to: file)
        _ = try await work.store.addPDF(file, label: "Appendix", to: key)
        #expect(await eventually { self.work.catalogue.paper(key)?.parts.count == 2 })
    }

    deinit { removeFolder(root) }
}

@MainActor private let reading = Feature(views: [WorkspaceView(id: WorkspaceTab.reader) { _, _ in NSViewController() }])

/// Remembers what it was asked.
@MainActor private final class FakeReader: ReaderActions {
    var isSelecting = false
    var asked: [String] = []
    func scroll(lines: Int) { asked.append("scroll \(lines)") }
    func scroll(halfPages: Int) { asked.append("half \(halfPages)") }
    func goToStart() { asked.append("start") }
    func goToEnd() { asked.append("end") }
    func goToPage(_ number: Int) { asked.append("page \(number)") }
    func beginFind() { asked.append("find") }
    func goToMatch(_ offset: Int) { asked.append("match \(offset)") }
    func goToHighlight(_ offset: Int) { asked.append("highlight \(offset)") }
    func goInHistory(_ offset: Int) { asked.append("history \(offset)") }
    func reveal(highlight id: String) { asked.append("reveal \(id)") }
}

/// A list as either side panel would have.
@MainActor private final class FakeList: ListActions {
    var asked: [String] = []
    func move(rows: Int) { asked.append("move \(rows)") }
    func goToStart() { asked.append("start") }
    func goToEnd() { asked.append("end") }
    func openSelected() { asked.append("open") }
}

@MainActor private extension Workspace {
    /// Presses keys as the app will, and gives the ids of the commands that ran.
    func press(_ text: String, _ engine: inout KeyEngine) throws -> [String] {
        try Key.sequence(text).compactMap { key in
            guard case .run(let id, let count) = engine.feed(key, mode: mode) else { return nil }
            run(id, count: count)
            return id
        }
    }

    func keyEngine() -> KeyEngine {
        let map = KeyMap(commands: registry.commands, views: registry.views, user: [])
        #expect(map.problemsWithDefaults == [])
        return KeyEngine(bindings: map.bindings)
    }
}

// MARK: Tabs

@MainActor @Test func openingTwiceKeepsOneTab() async throws {
    let room = try await Room()
    let work = room.work
    for key in room.keys + [room.keys[1]] { work.open(key) }
    #expect(work.tabs.map(\.paper) == room.keys)
    #expect(work.current?.paper == room.keys[1])
    #expect(work.current?.part == "main")
    #expect(work.focus == .reader)

    try work.close(#require(work.current))
    #expect(work.tabs.map(\.paper) == [room.keys[0], room.keys[2]])
    #expect(work.current?.paper == room.keys[0])
    // Without a left neighbour, the right one.
    try work.close(#require(work.current))
    #expect(work.current?.paper == room.keys[2])
    let last = try #require(work.current)
    work.close(last)
    #expect(work.tabs.isEmpty && work.current == nil)
    #expect(work.focus == .catalogue && work.showsCatalogue)
    work.close(last)
}

@MainActor @Test func aPaperTakesThePlaceOfTheOneOnShow() async throws {
    let room = try await Room()
    let work = room.work, keys = room.keys
    // Nothing is on show yet, and then a view that is not a paper stays.
    work.open(keys[0], inPlace: true)
    work.open(keys[1])
    work.current = work.tabs[0]
    let reading = work.tabs[0].id
    work.open(keys[2], highlight: "h1", inPlace: true)
    #expect(work.tabs.map(\.paper) == [keys[2], keys[1]] && work.currentPaper?.id == keys[2])
    #expect(work.currentHighlight == "h1" && work.focus == .reader)
    // The reader's last word comes when its tab is gone already.
    work.keep(PagePosition(page: 2, y: 50), of: "main", in: reading)
    // One that has a tab is shown there, and the other stays.
    work.open(keys[1], inPlace: true)
    #expect(work.tabs.map(\.paper) == [keys[2], keys[1]] && work.currentPaper?.id == keys[1])

    // Each opens where it was left, also after the app was closed.
    let again = room.reopened()
    try await again.restore(from: #require(work.saved()))
    for work in [work, again] {
        work.open(keys[0], inPlace: true)
        #expect(work.tabs.map(\.paper) == [keys[2], keys[0]])
        #expect(work.current?.positions == ["main": PagePosition(page: 2, y: 50)])
    }
    try work.close(#require(work.current))
    #expect(work.left.map(\.paper) == [keys[1], keys[0]])
    work.close(paper: keys[0])
    #expect(work.left.map(\.paper) == [keys[1]], "it was removed")
}

@MainActor @Test func aViewKeepsItsTab() async throws {
    let room = try await Room()
    room.work.open(view: "nodes")
    room.work.open(room.keys[0], inPlace: true)
    #expect(room.work.tabs.map(\.paper) == [nil, room.keys[0]])
}

@MainActor @Test func closingAnotherTabKeepsTheCurrentOne() async throws {
    let room = try await Room()
    let work = room.work
    room.keys.forEach { work.open($0) }
    work.currentHighlight = "h1"
    // The tab strip may hold an earlier copy of the tab.
    let old = work.tabs[0]
    work.tabs[0].positions["main"] = PagePosition(page: 2)
    work.close(old)
    #expect(work.tabs.map(\.paper) == [room.keys[1], room.keys[2]])
    #expect(work.current?.paper == room.keys[2])
    #expect(work.currentHighlight == "h1")
}

@MainActor @Test func currentTabIsOneOfTheTabs() async throws {
    let room = try await Room()
    let work = room.work
    room.keys.forEach { work.open($0) }
    work.currentHighlight = "h1"
    work.current?.positions["main"] = PagePosition(page: 2, y: 100)
    #expect(work.tabs[2].positions["main"] == PagePosition(page: 2, y: 100))
    #expect(work.currentHighlight == "h1")
    // Ids of highlights are only unique within a paper.
    work.current = work.tabs[0]
    #expect(work.tabs.count == 3)
    #expect(work.currentHighlight == nil)
    #expect(work.currentPaper?.id == room.keys[0])
    work.currentHighlight = "h1"
    work.tabs.removeFirst()
    #expect(work.current == nil && work.currentHighlight == nil)
}

@MainActor @Test func openingAtAHighlight() async throws {
    let room = try await Room()
    let work = room.work
    let key = room.keys[0]
    try await room.addAppendix(to: key)
    let reader = FakeReader()
    work.reader = reader

    work.open(key, highlight: "h4")
    #expect(work.currentHighlight == "h4")
    #expect(work.current?.positions["main"]?.page == 2)
    #expect(reader.asked.isEmpty)
    // It shows already, so the reader is told, even to go back to the same one.
    work.open(key, highlight: "h4")
    #expect(reader.asked == ["reveal h4"])

    work.open(key, part: "appendix")
    #expect(work.current?.part == "appendix")
    #expect(work.currentHighlight == nil)
    work.open(key)
    #expect(work.current?.part == "appendix")
    // The highlight knows its PDF.
    work.open(key, part: "appendix", highlight: "h0")
    #expect(work.current?.part == "main")
    #expect(work.currentHighlight == "h0")
    // The same when a command switches the PDF.
    work.current?.part = "appendix"
    #expect(work.currentHighlight == nil)
    work.current?.part = "main"
    work.open(key, part: "nothing", highlight: "nothing")
    #expect(work.current?.part == "main")
    #expect(work.tabs.count == 1)
}

@MainActor @Test func openingWhatIsNotThere() async throws {
    let room = try await Room(papers: 1)
    room.work.open("nobody2020here")
    let new = Reference(type: "article", key: "new2026paper", fields: ["title": "New"])
    _ = try await room.work.store.add(new, pdf: nil)
    // The catalogue may not have heard of it yet.
    room.work.open("new2026paper")
    #expect(await eventually { room.work.current?.paper == "new2026paper" })
    #expect(room.work.tabs.count == 1)
    #expect(room.work.current?.part == nil)
}

@MainActor @Test func viewsWithoutAPaper() async throws {
    let room = try await Room()
    room.work.open(view: "nodes")
    room.work.open(room.keys[0])
    room.work.open(view: "nodes")
    #expect(room.work.tabs.count == 2)
    #expect(room.work.current == WorkspaceTab(view: "nodes"))
    #expect(room.work.currentPaper == nil)
}

// MARK: Focus and mode

@MainActor @Test func modeFollowsFocusAndSelection() async throws {
    let room = try await Room()
    let work = room.work
    #expect(work.mode == .list)
    let reader = FakeReader()
    work.open(room.keys[0])
    work.reader = reader
    #expect(work.mode == .reader)
    reader.isSelecting = true
    #expect(work.mode == .select)
    work.focus = .panel
    #expect(work.mode == .list)
}

@MainActor @Test func aViewHasKeysOfItsOwn() async throws {
    var moved: [Int] = []
    let nodeKeys = Mode("nodes")
    let nodes = Feature(
        commands: [
            Command(id: "node-down", title: "Down", mode: nodeKeys, keys: ["j"]) { _, count in moved.append(count ?? 1) },
            Command(id: "node-up", title: "Up", mode: nodeKeys, keys: ["k"]) { _, count in moved.append(-(count ?? 1)) },
            Command(id: "node-open", title: "Open", mode: nodeKeys, keys: ["<CR>"]) { work, _ in work.close(WorkspaceTab(view: "nodes")) },
        ],
        views: [WorkspaceView(id: "nodes") { _, _ in NSViewController() }])
    let scroll = Feature(commands: [
        Command(id: "scroll-down", title: "Down", mode: .reader, keys: ["j"]) { work, count in work.reader?.scroll(lines: count ?? 1) },
        Command(id: "highlight", title: "Highlight", mode: .select, keys: ["<CR>"]) { _, _ in },
    ])
    let room = try await Room(features: [scroll, nodes])
    let work = room.work
    let reader = FakeReader()
    var engine = work.keyEngine()
    work.open(room.keys[0])
    work.reader = reader
    #expect(try work.press("2j", &engine) == ["scroll-down"])
    work.open(view: "nodes")
    #expect(work.mode == nodeKeys)
    #expect(try work.press("j3k<CR>", &engine) == ["node-down", "node-up", "node-open"])
    #expect(moved == [1, -3])
    #expect(try work.press("j", &engine) == ["scroll-down"])
    #expect(reader.asked == ["scroll 2", "scroll 1"])
    // The side panels keep the list keys whatever is in the centre.
    work.open(view: "nodes")
    work.focus = .panel
    #expect(work.mode == .list)
}

@MainActor @Test func listKeysMoveTheListInFocus() async throws {
    let lists = Feature(
        commands: [
            Command(id: "list-down", title: "Down", mode: .list, keys: ["j"]) { work, count in work.list?.move(rows: count ?? 1) },
            Command(id: "list-open", title: "Open", mode: .list, keys: ["<CR>"]) { work, _ in work.list?.openSelected() },
        ],
        views: [WorkspaceView(id: "results", mode: .list) { _, _ in NSViewController() }])
    let room = try await Room(features: [lists])
    let work = room.work
    let (catalogue, panel, results) = (FakeList(), FakeList(), FakeList())
    var engine = work.keyEngine()
    work.focus = .catalogue
    work.list = catalogue
    _ = try work.press("j", &engine)
    work.focus = .panel
    work.list = panel
    _ = try work.press("3j<CR>", &engine)
    #expect(catalogue.asked == ["move 1"])
    #expect(panel.asked == ["move 3", "open"])

    // While reading, no list has the focus.
    work.open(room.keys[0])
    #expect(work.list == nil)
    work.run("list-down")
    #expect(panel.asked.count == 2)
    // A list in the centre has the same keys.
    work.open(view: "results")
    work.list = results
    _ = try work.press("j", &engine)
    #expect(results.asked == ["move 1"])
}

@MainActor @Test func aHiddenReaderGetsNothing() async throws {
    let scroll = Command(id: "scroll-down", title: "Scroll", mode: .reader, keys: ["j"]) { work, count in
        work.reader?.scroll(lines: count ?? 1)
    }
    let room = try await Room(features: [Feature(commands: [scroll])])
    let work = room.work
    work.open(room.keys[0])
    let reader = FakeReader()
    reader.isSelecting = true
    work.reader = reader
    #expect(work.mode == .select)

    work.open(view: "nodes")
    #expect(work.mode != .select && work.mode != .reader)
    #expect(work.reader == nil)
    work.run("scroll-down")
    #expect(reader.asked == [])
    // Back in its tab it is there again.
    work.open(room.keys[0])
    #expect(work.mode == .select)
    work.run("scroll-down")
    #expect(reader.asked == ["scroll 1"])
}

@MainActor @Test func focusIsNeverOutOfSight() async throws {
    let room = try await Room()
    let work = room.work
    work.focus = .panel
    work.showsPanel = false
    #expect(work.focus == .reader)
    work.showsCatalogue = false
    work.focus = .catalogue
    #expect(work.showsCatalogue && !work.showsPanel)
    work.focus = .panel
    #expect(work.showsPanel)
}

// MARK: Commands and features

@MainActor @Test func runningCommands() async throws {
    var ran: [Int?] = []
    let feature = Feature(commands: [
        Command(id: "down", title: "Down", mode: .reader, keys: ["j"]) { work, count in
            ran.append(count)
            work.reader?.scroll(lines: count ?? 1)
        },
        Command(id: "never", title: "Never", isAvailable: { _ in false }) { _, _ in ran.append(-1) },
        Command(id: "paper", title: "Paper", isAvailable: { $0.currentPaper != nil }) { _, _ in ran.append(-2) },
    ])
    let room = try await Room(features: [feature])
    let reader = FakeReader()
    room.work.open(room.keys[0])
    room.work.reader = reader
    room.work.run("down", count: 5)
    room.work.run("down")
    try room.work.close(#require(room.work.current))
    for id in ["never", "paper", "nobody", ""] { room.work.run(id, count: 3) }
    #expect(ran == [5, nil])
    #expect(reader.asked == ["scroll 5", "scroll 1"])
    #expect(room.work.availableCommands.map(\.id) == ["down"])
    room.work.open(room.keys[0])
    #expect(room.work.availableCommands.map(\.id) == ["down", "paper"])
}

@MainActor @Test func duplicateCommandIDsAreRefused() {
    var ran = ""
    let one = Feature(commands: [Command(id: "open", title: "Open a paper") { _, _ in ran = "one" }])
    let two = Feature(commands: [
        Command(id: "open", title: "Open the door") { _, _ in ran = "two" }, Command(id: "shut", title: "Shut") { _, _ in },
    ])
    let registry = FeatureRegistry([one, two])
    #expect(registry.commands.map(\.title) == ["Open a paper", "Shut"])
    #expect(registry.problems.count == 1)
    for title in ["Open a paper", "Open the door"] { #expect(registry.problems.first?.contains(title) == true) }
    let work = Workspace(store: LibraryStore(root: URL(filePath: "/nowhere")), features: [one, two])
    work.run("open")
    #expect(ran == "one")
}

private struct NoSource: Source {
    let id: String
    func draft(from input: SourceInput, used: Set<String>) async throws -> Draft? { nil }
}

@MainActor @Test func aFeaturePlugsInWhole() {
    let view = { @MainActor (_: Paper, _: Workspace) in AnyView(EmptyView()) }
    let nodes = Feature(
        commands: [Command(id: "nodes", title: "Show nodes", keys: ["<D-n>"]) { work, _ in work.open(view: "nodes") }],
        panels: [PanelSection(id: "near", order: 5, view: view)],
        views: [WorkspaceView(id: "nodes") { _, _ in NSViewController() }],
        sources: [NoSource(id: "files")])
    let other = Feature(
        panels: [
            PanelSection(id: "first", order: 1, view: view), PanelSection(id: "near", order: 0, view: view),
            PanelSection(id: "last", order: 5, view: view),
        ],
        views: [WorkspaceView(id: "nodes") { _, _ in NSViewController() }], sources: [NoSource(id: "files")])
    let registry = FeatureRegistry([nodes, Feature(), other])
    #expect(registry.panels.map(\.id) == ["first", "near", "last"])
    #expect(registry.views.map(\.id) == ["nodes"])
    #expect(registry.sources.map(\.id) == ["files"])
    #expect(registry.view("nodes") != nil && registry.view("nobody") == nil)
    #expect(registry.problems.count == 3)

    let work = Workspace(store: LibraryStore(root: URL(filePath: "/nowhere")), features: [nodes])
    var engine = KeyEngine(bindings: KeyMap(commands: work.registry.commands, views: work.registry.views, user: []).bindings)
    #expect(engine.feed(Key("n", .command), mode: .reader) == .run("nodes", nil))
    work.run("nodes")
    #expect(work.current?.view == "nodes")
}

@MainActor @Test func nothingIsConfirmedUntilSomebodyAsks() async throws {
    let room = try await Room(papers: 1)
    #expect(await room.work.confirm(LossQuestion("Delete?", button: "Delete")) == false)
    var asked: LossQuestion?
    room.work.confirm = {
        asked = $0; return true
    }
    let question = LossQuestion("Delete the highlight?", details: "Its thought goes too.", button: "Delete")
    #expect(await room.work.confirm(question))
    #expect(asked == question)
}

// MARK: Coming back

@MainActor @Test func workspaceComesBack() async throws {
    let room = try await Room()
    let work = room.work
    try await room.addAppendix(to: room.keys[1])
    room.keys.forEach { work.open($0) }
    work.open(room.keys[1], part: "appendix")
    work.current?.positions = ["main": PagePosition(page: 2, y: 310.5), "appendix": PagePosition(page: 0)]
    work.focus = .reader
    work.showsPanel = false

    let again = room.reopened()
    try await again.restore(from: #require(work.saved()))
    #expect(again.tabs == work.tabs)
    #expect(again.current == work.current)
    #expect(!again.showsPanel && again.showsCatalogue)
    #expect(again.focus == .reader)
}

@MainActor @Test func whatIsGoneIsDroppedQuietly() async throws {
    let nodes = Feature(views: [WorkspaceView(id: "nodes") { _, _ in NSViewController() }])
    let room = try await Room(features: [nodes])
    let work = room.work
    try await room.addAppendix(to: room.keys[1])
    room.keys.forEach { work.open($0) }
    work.open(view: "nodes")
    work.open(room.keys[1], part: "appendix")
    work.tabs[0].positions = ["main": PagePosition(page: 1), "gone": PagePosition(page: 1)]
    let saved = try #require(work.saved())
    try await work.store.remove(room.keys[2])
    try await work.store.removePDF("appendix", from: room.keys[1])

    let again = room.reopened()
    await again.restore(from: saved)
    // A tab whose PDF is gone shows another PDF of the paper.
    #expect(again.tabs.map(\.paper) == [room.keys[0], room.keys[1]])
    #expect(again.tabs.map(\.part) == ["main", "main"])
    #expect(again.tabs.first?.positions == ["main": PagePosition(page: 1)])
    #expect(again.current?.paper == room.keys[1])
}

@MainActor @Test func olderAndBrokenStatesDoNoHarm() async throws {
    let room = try await Room()
    let key = room.keys[0]
    for text in ["", "nonsense", "[]", "{}", #"{"tabs": 3, "current": "x"}"#] {
        let work = room.reopened()
        await work.restore(from: Data(text.utf8))
        #expect(work.tabs.isEmpty && work.current == nil && work.showsCatalogue && work.showsPanel, "\(text)")
    }
    let old = """
        {"tabs": [{"paper": "\(key)"}, 7, {"view": "reader"}, {"view": "reader", "paper": "\(key)"},
          {"view": "reader", "paper": "\(key)", "part": "main"}, {"view": "reader", "paper": "\(room.keys[1])", "positions": {"main": {"page": -4}}}],
         "current": {"was": "something else"}, "showsPanel": false, "extra": 1}
        """
    let work = room.reopened()
    await work.restore(from: Data(old.utf8))
    #expect(work.tabs.map(\.paper) == [key, room.keys[1]])
    #expect(work.tabs.last?.positions.isEmpty == true)
    #expect(work.current == work.tabs.first)
    #expect(!work.showsPanel)
}

@MainActor @Test func restoringWaitsForAFolderOutOfReach() async throws {
    let room = try await Room()
    room.keys.forEach { room.work.open($0) }
    let saved = try #require(room.work.saved())
    let away = room.root.appendingPathExtension("away")
    try FileManager.default.moveItem(at: room.root, to: away)
    let again = room.reopened()
    #expect(await again.restore(from: saved) == false)
    #expect(again.tabs.isEmpty && !again.catalogue.isRead)

    try FileManager.default.moveItem(at: away, to: room.root)
    #expect(await eventually { again.catalogue.isRead })
    #expect(await again.restore(from: saved))
    #expect(again.tabs == room.work.tabs)
}

@MainActor @Test func restoringKeepsWhatWasOpenedMeanwhile() async throws {
    let room = try await Room()
    room.keys.prefix(2).forEach { room.work.open($0) }
    let again = room.reopened()
    await again.catalogue.loaded()
    again.open(room.keys[2])
    again.open(room.keys[0], highlight: "h1")
    try await again.restore(from: #require(room.work.saved()))
    #expect(again.tabs.map(\.paper) == [room.keys[1], room.keys[2], room.keys[0]])
    #expect(again.current?.paper == room.keys[0])
    #expect(again.currentHighlight == "h1")
}

@MainActor @Test func nothingIsKeptBeforeRestoring() async throws {
    let room = try await Room()
    let away = room.root.appendingPathExtension("away")
    try FileManager.default.moveItem(at: room.root, to: away)
    let work = room.reopened()
    #expect(work.saved() == nil)
    await work.restore(from: Data("{}".utf8))
    #expect(work.saved() == nil)
    try FileManager.default.moveItem(at: away, to: room.root)
    #expect(await eventually { work.catalogue.isRead })
    #expect(work.saved() == nil)
    await work.restore(from: Data("{}".utf8))
    #expect(work.saved()?.isEmpty == false)
}

@MainActor @Test func aTabWithoutItsPDFShowsAnotherOne() async throws {
    let room = try await Room()
    let text = """
        {"tabs": [{"paper": "\(room.keys[0])", "part": "gone", "positions": {"gone": {"page": 3}, "main": {"page": 2}}},
          {"paper": "\(room.keys[1])"}], "current": "reader/\(room.keys[0])"}
        """
    let again = room.reopened()
    await again.restore(from: Data(text.utf8))
    #expect(again.current?.part == "main")
    #expect(again.current?.positions == ["main": PagePosition(page: 2)])
    // It had no PDF when it was kept, and has one now.
    #expect(again.tabs.last?.part == "main")
}

@MainActor @Test func aLateRestoreLeavesFocusAndPanelsAlone() async throws {
    let room = try await Room()
    room.work.open(room.keys[0])
    room.work.showsCatalogue = false
    let saved = try #require(room.work.saved())

    let again = room.reopened()
    again.showsPanel = false
    again.focus = .catalogue
    again.focus = .reader
    again.focus = .catalogue
    await again.restore(from: saved)
    #expect(again.current?.paper == room.keys[0])
    #expect(again.focus == .catalogue && again.showsCatalogue)
    #expect(!again.showsPanel)
}

@MainActor @Test func aDelayedOpenDoesNotTakeOver() async throws {
    let room = try await Room()
    let again = room.reopened()
    // Nothing is read yet, so both wait.
    again.open(room.keys[0])
    again.open(room.keys[1])
    #expect(again.tabs.isEmpty)
    #expect(await eventually { again.tabs.count == 2 })
    #expect(again.current?.paper == room.keys[1])

    // The user went on to something else before the paper came.
    let late = room.reopened()
    late.open(room.keys[0])
    late.focus = .panel
    late.showsPanel = true
    #expect(await eventually { late.tabs.count == 1 })
    #expect(late.current == nil && late.focus == .panel)
}

/// Its tab stays behind, at the place where the user left the paper.
@MainActor @Test func aLateTabIsWhereThePaperWasLeft() async throws {
    let room = try await Room()
    let key = room.keys[0], place = PagePosition(page: 5, y: 100)
    let late = room.reopened()
    late.left = [WorkspaceTab(paper: key, part: "main", positions: ["main": place])]
    late.open(key)
    late.focus = .panel
    #expect(await eventually { late.tabs.count == 1 })
    #expect(late.tabs.first?.positions == ["main": place] && late.current == nil)
    // It is in one place only.
    #expect(late.left.isEmpty)
}

/// Its page is one of the earlier PDF.
@MainActor @Test func aLateTabDoesNotGoToAHighlightThatWasNotFound() async throws {
    let room = try await Room()
    let key = room.keys[0], store = room.work.store
    let old = try #require(await store.paper(key)?.highlights)
    try await store.setHighlights(
        old.map { mark in
            var mark = mark
            if mark.id == "h4" { mark.notFound = true }
            return mark
        }, was: old, in: key)
    let late = room.reopened()
    late.open(key, highlight: "h4")
    late.focus = .panel
    #expect(await eventually { late.tabs.count == 1 })
    #expect(late.tabs.first?.part == "main" && late.tabs.first?.positions.isEmpty == true)
}

@MainActor @Test func unsavedWordsStayWithTheirFeature() async throws {
    let work = try await Room(papers: 1).work
    func words(_ words: String) -> Workspace.Unsaved { .init(id: "1", words: words, why: "") {} }
    work.setUnsaved([words("one")], of: "a")
    work.setUnsaved([words("two")], of: "b")
    #expect(work.unsaved.map(\.words) == ["one", "two"] && Set(work.unsaved.map(\.id)).count == 2)
    work.setUnsaved([], of: "a")
    #expect(work.unsaved.map(\.words) == ["two"])
}

@MainActor @Test func nothingIsLeftOfADelayedOpen() async throws {
    let room = try await Room()
    let later = room.reopened()
    later.open(room.keys[1])
    #expect(later.waitingOpens.count == 1)
    #expect(await eventually { later.current?.paper == room.keys[1] })
    #expect(await eventually { later.waitingOpens.isEmpty })
}

@MainActor @Test func anOpenedLinkWinsOverTheTabsOfLastTime() async throws {
    let room = try await Room()
    room.work.open(room.keys[0])
    let saved = try #require(room.work.saved())
    let again = room.reopened()
    again.open(room.keys[1], highlight: "h2")
    await again.restore(from: saved)
    #expect(await eventually { again.current?.paper == room.keys[1] })
    #expect(again.tabs.count == 2)
    #expect(again.currentHighlight == "h2")
}

@MainActor @Test func anOpenWaitsForAFolderOutOfReach() async throws {
    let room = try await Room()
    let away = room.root.appendingPathExtension("away")
    try FileManager.default.moveItem(at: room.root, to: away)
    let again = room.reopened()
    await again.catalogue.loaded()
    again.open(room.keys[1], highlight: "h1")
    try await Task.sleep(for: .milliseconds(100))
    #expect(again.tabs.isEmpty)
    try FileManager.default.moveItem(at: away, to: room.root)
    #expect(await eventually { again.current?.paper == room.keys[1] })
    #expect(again.currentHighlight == "h1")
}

@MainActor @Test func aHighlightOpenedBeforeTheReaderSwitched() async throws {
    let room = try await Room()
    let work = room.work
    let old = FakeReader()
    work.open(room.keys[0])
    work.reader = old
    // The new tab's reader has not appeared yet.
    work.open(room.keys[1])
    work.open(room.keys[1], highlight: "h4")
    #expect(work.current?.positions["main"]?.page == 2)
    #expect(old.asked == [])
    #expect(work.currentHighlight == "h4")
}

@MainActor @Test func oneImpossiblePositionDoesNotLoseTheOthers() async throws {
    let room = try await Room()
    try await room.addAppendix(to: room.keys[0])
    room.work.open(room.keys[0])
    room.work.current?.positions = ["main": PagePosition(page: 1, y: .nan), "appendix": PagePosition(page: 0, y: 12)]
    let again = room.reopened()
    try await again.restore(from: #require(room.work.saved()))
    #expect(again.current?.positions == ["main": PagePosition(page: 1), "appendix": PagePosition(page: 0, y: 12)])

    // As an earlier version may have written it.
    let text = """
        {"tabs": [{"paper": "\(room.keys[0])", "part": "main",
          "positions": {"main": {"page": 1, "y": "inf"}, "appendix": {"page": 0, "y": 12}}}]}
        """
    let old = room.reopened()
    await old.restore(from: Data(text.utf8))
    #expect(old.current?.positions == ["main": PagePosition(page: 1), "appendix": PagePosition(page: 0, y: 12)])
}

@MainActor @Test func aListIsOnlyThereWhereItWasSet() async throws {
    let room = try await Room()
    let work = room.work
    let list = FakeList()
    work.open(room.keys[0])
    work.focus = .catalogue
    work.list = list
    #expect(work.list === list)
    work.focus = .panel
    // The panel has no list of its own, and the keys must not move the one before.
    #expect(work.list == nil)
    work.focus = .catalogue
    work.open(room.keys[1])
    work.focus = .catalogue
    #expect(work.list == nil)
    work.list = list
    #expect(work.list === list)
}

@MainActor @Test func whatIsShownDoesNotChangeWithThePage() async throws {
    let room = try await Room()
    let work = room.work
    work.open(room.keys[0])
    #expect(work.shown == Workspace.Shown(view: "reader", paper: room.keys[0], part: "main"))
    #expect(work.openPapers == [room.keys[0]])
    var changes = 0
    withObservationTracking {
        _ = (work.shown, work.openPapers)
    } onChange: {
        MainActor.assumeIsolated { changes += 1 }
    }
    work.current?.positions["main"] = PagePosition(page: 2)
    #expect(changes == 0)
    work.open(room.keys[1])
    #expect(changes == 1)
    #expect(work.openPapers == [room.keys[0], room.keys[1]])
    work.current = nil
    #expect(work.shown == nil)
}

private final class Memory { var number = 0 }

@MainActor @Test func aFeatureKeepsItsStateWithTheWorkspace() async throws {
    let room = try await Room(papers: 1)
    room.work.state { _ in Memory() }.number = 7
    #expect(room.work.state { _ in Memory() }.number == 7)
    #expect(room.reopened().state { _ in Memory() }.number == 0)
}

@MainActor @Test func closingWaitsForUnfinishedWork() async throws {
    let room = try await Room(papers: 1)
    var isDone = false
    room.work.beforeClosing {
        try? await Task.sleep(for: .milliseconds(20))
        isDone = true
        return nil
    }
    room.work.beforeClosing { "One thing is not saved." }
    #expect(await room.work.finish() == ["One thing is not saved."])
    #expect(isDone)
}

@MainActor @Test func aSecondWaitForTextSettlesTheFirst() async throws {
    let work = try await Room(papers: 1).work
    var held = "ab"
    work.takeHeldText = {
        defer { held = "" }; return held
    }
    var got: [String] = []
    work.expectText { got.append("first \($0)") }
    work.expectText { got.append("second \($0)") }
    #expect(got == ["first ab"] && work.isExpectingText)
    work.isExpectingText = false
    work.waitForText()
    #expect(got == ["first ab"])
}

/// When nobody takes them, the user is told.
@MainActor @Test func lettersWithoutAPlaceAreNamed() async throws {
    let work = try await Room(papers: 1).work
    var held = ""
    work.takeHeldText = {
        defer { held = "" }; return held
    }
    work.expectText()
    work.endWait()
    #expect(work.notice == nil && !work.isExpectingText)
    held = "ab"
    work.expectText()
    work.endWait()
    #expect(work.notice?.contains("“ab”") == true)
}

@MainActor @Test func aLostPlaceIsWantedAgainAtTheFirstLetter() async throws {
    let work = try await Room(papers: 1).work
    var (calls, late) = (0, 0)
    work.expectText(afterLetter: { calls += 1 }, orElse: { _ in late += 1 })
    try await Task.sleep(for: work.patienceForText + .milliseconds(300))
    #expect(calls == 0 && late == 0 && work.isExpectingText)
    work.waitForText()
    work.waitForText()
    #expect(calls == 1)
    #expect(await eventually { late == 1 })
    #expect(!work.isExpectingText)
}
