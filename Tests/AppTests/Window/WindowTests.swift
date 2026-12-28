import AppKit
import Kit
import Library
import SwiftUI
import Testing

@testable import App

@MainActor private func ids(_ room: Room) -> [PaletteModel.Item.Target] { room.shell.palette.items.map(\.target) }

private struct Marker: NSViewRepresentable {
    func makeNSView(context: Context) -> MarkerView { MarkerView() }
    func updateNSView(_ view: MarkerView, context: Context) {}
}
private final class MarkerView: NSView {}
extension NSViewController {
    fileprivate convenience init(view: NSView) {
        self.init(nibName: nil, bundle: nil)
        self.view = view
    }
}

extension AppTests {
    @Test func menusAndPaletteShareOneList() async throws {
        let room = try await Room()
        room.open(0, highlight: "h0")
        let registered = Set(room.work.registry.commands.map(\.id))
        #expect(Set(room.window.menu.commands.map(\.command)) == registered)
        #expect(room.window.menu.commands.count == registered.count)

        room.press("k", .command)
        #expect(room.shell.palette.isOpen)
        let offered = room.shell.palette.items.compactMap { item in
            if case .command(let id) = item.target { (id, item.title, item.keys) } else { nil }
        }
        #expect(Set(offered.map(\.0)) == Set(room.work.availableCommands.map(\.id)).subtracting(["palette"]))
        for (id, title, keys) in offered {
            let item = room.window.menu.commands.first { $0.command == id }
            #expect(item?.title == title)
            #expect(item?.keys == keys)
        }
    }

    @Test func paletteListsPapersToo() async throws {
        let room = try await Room()
        room.press("k", .command)
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        room.press("xu niche")
        #expect(room.shell.palette.query == "xu niche")
        room.press("\r")
        #expect(!room.shell.palette.isOpen)
        #expect(room.work.currentPaper?.id == Room.xu)
        #expect(room.work.focus == .reader)

        room.work.run("palette")
        room.shell.palette.query = "xu niche"
        #expect(await room.eventually { room.shell.palette.items.first?.target == .paper(Room.xu) })
        #expect(room.shell.palette.items.first?.title == "Xu et al. 2020")
        #expect(room.shell.palette.items.first?.detail == "Future of the human climate niche")
    }

    @Test func paletteStartsWithWhatIsLikely() async throws {
        let room = try await Room()
        for number in [0, 1, 2] { room.open(number) }
        room.work.run("palette")
        // The paper on show is no use, and the latest before it comes first.
        #expect(ids(room).prefix(2) == [.paper(room.key(1)), .paper(room.key(0))])
        let commands = room.shell.palette.items.dropFirst(2)
        #expect(!commands.contains { $0.isPaper })
        // Then what one does with a paper, and among the others those with a key.
        let first: Set<PaletteModel.Item.Target> = [
            .command("add-pdf"), .command("begin-find"), .command("set-groups"), .command("replace-pdf"), .command("set-tags"),
            .command("open-through-library"),
        ]
        #expect(Set(commands.prefix(first.count).map(\.target)) == first)
        let usual = Set(room.work.registry.commands.filter { $0.standing == .usual }.map { PaletteModel.Item.Target.command($0.id) })
        let isKeyed = commands.filter { usual.contains($0.target) }.map { $0.keys != nil }
        #expect(isKeyed.first == true)
        let keyedFirst = isKeyed.sorted { $0 && !$1 }
        #expect(isKeyed == keyedFirst)
        room.shell.palette.close()

        // In a list, moving by a row is for keys and not for the top of the palette.
        room.work.focus = .catalogue
        room.window.catchUp()
        room.work.run("palette")
        let standings = ids(room).compactMap { target -> Command.Standing? in
            if case .command(let id) = target { room.work.registry.command(id)?.standing } else { nil }
        }
        #expect(standings.map(\.rawValue) == standings.map(\.rawValue).sorted())
        #expect(room.work.registry.command("list-down")?.standing == .last && ids(room).contains(.command("list-down")))
    }

    @Test func workspaceComesBack() async throws {
        let room = try await Room()
        try await room.addAppendix(to: room.key(1))
        room.open(0)
        room.open(1)
        room.press("ga")
        let appendix = room.work.current?.part
        #expect(appendix != "main")
        room.work.current?.positions["main"] = PagePosition(page: 2, y: 300)
        room.press("\\")
        #expect(!room.work.showsCatalogue && !room.work.showsPanel)
        room.work.showsCatalogue = true
        let saved = try #require(room.work.saved())

        let again = try await Room.window(of: room.root, reader: FakeReader(), saved: saved)
        #expect(again.workspace.tabs == room.work.tabs)
        #expect(again.workspace.current?.id == room.work.current?.id)
        #expect(again.workspace.current?.part == appendix)
        #expect(again.workspace.current?.positions["main"] == PagePosition(page: 2, y: 300))
        #expect(again.workspace.showsCatalogue && !again.workspace.showsPanel)
    }

    @Test func aNewFeatureNeedsOneLine() async throws {
        var ran = 0
        var made = 0
        let sample = Feature(
            commands: [Command(id: "count-words", title: "Count the Words", keys: ["gw"]) { _, _ in ran += 1 }],
            panels: [PanelSection(id: "sample", order: 10) { _, _ in AnyView(Marker()) }],
            views: [
                WorkspaceView(id: "map", title: "Map of Papers") { _, _ in
                    made += 1
                    return NSViewController(view: MarkerView())
                }
            ])
        let room = try await Room(features: [sample])
        room.open(0)
        #expect(await room.eventually { room.views(MarkerView.self).count == 1 })
        #expect(room.window.menu.commands.contains { $0.command == "count-words" && $0.keys == "gw" })
        room.press("gw")
        #expect(ran == 1)
        room.work.run("palette")
        #expect(ids(room).contains(.command("count-words")))
        room.shell.palette.close()

        room.work.open(view: "map")
        room.window.catchUp()
        #expect(made == 1)
        #expect(room.work.tabs.count == 2)
        // Its own view now, as the panel has nothing to say about a map.
        #expect(await room.eventually { room.views(MarkerView.self).count == 1 })
        #expect(room.work.registry.problems.isEmpty)
    }

    @Test func keysMoveThroughLists() async throws {
        let room = try await Room()
        #expect(room.work.focus == .catalogue)
        room.press("gg")
        let first = try #require(room.window.catalogue.selectedPaper)
        room.press("j")
        let second = try #require(room.window.catalogue.selectedPaper)
        #expect(first != second)
        room.press("k")
        #expect(room.window.catalogue.selectedPaper == first)
        room.press("G")
        let last = try #require(room.window.catalogue.selectedPaper)
        #expect(last != first)
        room.press("\r")
        #expect(room.work.currentPaper?.id == last)
        #expect(room.work.focus == .reader)

        room.open(0)
        room.press("l", .control)
        #expect(room.work.focus == .panel)
        room.press("jj")
        #expect(room.reader.revealed.count == 2)
        #expect(room.work.currentHighlight == room.reader.revealed.last)
        room.press("hh", .control)
        #expect(room.work.focus == .catalogue)
    }

    @Test func papersOpenInTheTabOnShowOrInOneOfTheirOwn() async throws {
        let room = try await Room()
        let table = try #require(room.views(CatalogueTable.self).first)
        func papers() -> [String?] { room.work.tabs.map(\.paper) }
        func wheel(_ paper: String) throws {
            let row = try #require((0..<table.numberOfRows).last { (table.menuAtRow($0), room.shell.chosenPaper()).1 == paper })
            let box = table.convert(table.rect(ofRow: row), to: nil)
            for (type, button) in [(CGEventType.otherMouseDown, CGMouseButton.center), (.otherMouseUp, .center)] {
                let made = try #require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: button))
                made.location = CGPoint(x: box.midX, y: (NSScreen.screens.first?.frame.height ?? 0) - box.midY)
                let event = try #require(NSEvent(cgEvent: made))
                if type == .otherMouseDown { table.otherMouseDown(with: event) } else { table.otherMouseUp(with: event) }
            }
        }
        room.press("gg\r")
        let first = try #require(room.work.currentPaper?.id)
        room.press("h", .control)
        room.press("G\r")
        let last = try #require(room.work.currentPaper?.id)
        #expect(first != last && papers() == [last])
        // Command-Return leaves the one on show where it is.
        room.press("h", .control)
        let other = try #require([0, 1, 2].map(room.key).first { $0 != last && $0 != first })
        try wheel(first)
        #expect(papers() == [last, first] && room.work.currentPaper?.id == first)
        room.shell.query = other
        room.window.catchUp()
        room.work.focus = .catalogue
        room.window.catchUp()
        #expect(room.shell.chosenPaper() == other)
        room.window.run("open-in-new-tab")
        #expect(papers() == [last, first, other])

        // Through the tabs, from whatever panel the user is in.
        room.press("H")
        #expect(room.work.currentPaper?.id == first)
        room.press("h", .control)
        room.press("L")
        #expect(room.work.currentPaper?.id == other)
        room.press("L")
        #expect(room.work.currentPaper?.id == last)
    }

    @Test func searchTakesTheLetters() async throws {
        let room = try await Room()
        room.open(0)
        room.press("F", [.command, .shift])
        #expect(room.work.focus == .catalogue)
        // Each of these letters is a command elsewhere.
        room.press("xu")
        #expect(room.shell.query == "xu")
        #expect(room.work.tabs.count == 1)
        #expect(room.window.catalogue.selectedPaper == Room.xu)
        room.press("\r")
        #expect(room.work.currentPaper?.id == Room.xu)
    }

    @Test func settingsProblemsShowInLineOrder() async throws {
        let room = try await Room(settings: "[keys.any]\nx = \"nothing-like-it\"\nnonsense\nQ = \"close-tab\"\n")
        let texts = NoticeBar.texts(in: room.work)
        #expect(texts.count == 2)
        // One is found on reading the line, the other only against the commands there are.
        #expect(texts.first?.contains("nothing-like-it") == true)
        #expect(texts.last?.contains("line 3") == true)
        room.open(0)
        room.press("Q")
        #expect(room.work.tabs.isEmpty)
    }

    @Test func lettersWaitForTheirBox() async throws {
        let room = try await Room()
        room.open(0)
        // ":" and then at once, before the palette can have the keyboard. "x" would close the tab.
        room.press(":xu")
        #expect(await room.eventually { room.shell.palette.query == "xu" })
        #expect(room.work.tabs.count == 1)
    }

    @Test func onlyWhatIsThereIsOffered() async throws {
        let room = try await Room()
        room.work.open(Room.xu)
        room.window.catchUp()
        // Without a PDF the note in the centre asks for one, and the strip does not ask again.
        let strip = try #require(room.views(NSHostingView<PartStrip>.self).first)
        #expect(strip.isHidden)
        room.open(0)
        #expect(!strip.isHidden)
        let file = try #require(room.work.currentPaper.map { room.work.store.url(of: $0.parts[0], in: $0.id) })
        #expect(await room.eventually { room.shell.pageCounts.count(of: file) == 3 })
    }

    @Test func linksOpenTheirPlace() async throws {
        let room = try await Room()
        let link = try #require(URL(string: "carrel://\(room.key(1))/main/h3").flatMap(PaperLink.init))
        link.open(in: room.work)
        #expect(room.work.currentPaper?.id == room.key(1))
        #expect(room.work.currentHighlight == "h3")
        #expect(URL(string: "https://\(room.key(1))").flatMap(PaperLink.init) == nil)

        let lost = try #require(URL(string: "carrel://nobody2020").flatMap(PaperLink.init))
        lost.open(in: room.work)
        #expect(await room.eventually { room.work.notice?.contains("nobody2020") == true })
    }
}
