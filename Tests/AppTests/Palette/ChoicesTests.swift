import AppKit
import Foundation
import Kit
import Library
import PDFKit
import Reader
import Support
import Testing

@testable import App

extension AppTests {
    private static let sections = ["1 Introduction", "2 Methods", "2.1 Data", "2.2 Model", "3 Results"]

    private func offer(
        in room: Room, _ list: @escaping @MainActor () async -> [Choice], _ chosen: @escaping @MainActor (Int) -> Void = { _ in }
    ) {
        room.work.offer(Choices(heading: "Sections", prompt: "Go to a section", none: "There are no sections.", list: list, choose: chosen))
        room.window.catchUp()
    }
    private var few: [Choice] {
        Self.sections.map { Choice($0, level: $0.contains(".") ? 1 : 0, note: "p") }
    }

    @Test func aFeatureOffersAListInThePalette() async throws {
        let room = try await Room()
        room.open(0)
        var chosen: [Int] = []
        offer(in: room, { self.few }) { chosen.append($0) }
        let palette = room.shell.palette
        #expect(palette.isOpen)
        #expect(await room.eventually { palette.items.map(\.title) == Self.sections })
        #expect(palette.items.map(\.level) == [0, 0, 1, 1, 0])
        #expect(palette.items.allSatisfy { !$0.isPaper && $0.note == "p" })
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        room.press("mod")
        #expect(await room.eventually { palette.isUpToDate && palette.items.first?.title == "2.2 Model" })
        // Neither commands nor papers.
        #expect(palette.items.allSatisfy { Self.sections.contains($0.title) })
        room.press("\r")
        #expect(chosen == [3] && !palette.isOpen && room.work.focus == .reader)

        // Escape takes none, and afterwards the palette is what it was.
        offer(in: room, { self.few }) { chosen.append($0) }
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        room.press(Room.escape)
        #expect(chosen == [3] && !palette.isOpen)
        room.window.run("palette")
        #expect(palette.items.contains { $0.target == .command("close-tab") } && !palette.items.contains { $0.title == "2 Methods" })
    }

    /// The letters and Return may come before the list does.
    @Test func aListMayComeLate() async throws {
        let room = try await Room()
        room.open(0)
        var chosen: [Int] = []
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        offer(
            in: room,
            {
                for await _ in gate { break }
                return self.few
            }
        ) { chosen.append($0) }
        let palette = room.shell.palette
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        room.press("results\r")
        #expect(palette.isOpen && palette.items.isEmpty && chosen.isEmpty)
        #expect(palette.nothing == "One moment…")
        open.yield()
        #expect(await room.eventually { chosen == [4] })
        #expect(!palette.isOpen)

        // One closed before its list came stays closed, and does not fill the next one.
        let (slow, _) = AsyncStream.makeStream(of: Void.self)
        offer(
            in: room,
            {
                for await _ in slow { break }
                return self.few
            })
        palette.close()
        room.window.run("palette")
        try await room.settle()
        #expect(palette.items.contains { $0.target == .command("close-tab") } && !palette.items.contains { $0.title == "2 Methods" })
    }

    /// Return with nothing typed cannot mean anything in a list nobody has seen.
    @Test func returnBeforeTheListWithNothingTypedDoesNothing() async throws {
        let room = try await Room()
        room.open(0)
        var chosen: [Int] = []
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        offer(
            in: room,
            {
                for await _ in gate { break }
                return self.few
            }
        ) { chosen.append($0) }
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        room.press("\r")
        open.yield()
        #expect(await room.eventually { room.shell.palette.items.count == 5 })
        try await room.settle()
        #expect(chosen.isEmpty && room.shell.palette.isOpen)
    }

    @Test func anEmptyListSaysSo() async throws {
        let room = try await Room()
        offer(in: room, { [] })
        #expect(await room.eventually { room.shell.palette.nothing == "There are no sections." })
        #expect(room.shell.palette.isOpen && room.shell.palette.items.isEmpty)
    }

    /// Chosen from the palette itself, the list needs a field of its own that has the keyboard.
    @Test func aListOpenedFromThePaletteTakesTheLetters() async throws {
        let list = few
        let sample = Feature(commands: [
            Command(id: "sample-list", title: "Zebra List") { workspace, _ in
                workspace.offer(Choices(heading: "Sections", prompt: "Go", none: "", list: { list }, choose: { _ in }))
            }
        ])
        let room = try await Room(features: [sample])
        room.open(0)
        room.press("k", .command)
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        room.press("zebra\r")
        #expect(await room.eventually { room.shell.palette.items.count == 5 && room.window.window.firstResponder is NSTextView })
        #expect(!room.work.isExpectingText)
        room.press("data")
        #expect(room.shell.palette.query == "data")
        #expect(room.views(NSTextField.self).contains { $0.placeholderAttributedString?.string == "Go" })
        room.press(Room.escape)
        // The next key is a command again.
        room.press("\\")
        #expect(!room.work.showsPanel)
    }

    /// Only one of them can have the keyboard.
    @Test func aFormAndAListAreNeverOverEachOther() async throws {
        let room = try await readingRoom(), window = room.window
        let work = room.work, shell = Shell.of(work)
        window.run("go-to-section")
        #expect(shell.palette.isOpen)
        window.run("remove-pdf")
        #expect(shell.form is Question && !shell.palette.isOpen)
        let form = shell.form, position = work.current?.positions["main"]
        #expect(await room.eventually { window.window.firstResponder is FormGround })
        room.press("go")
        window.catchUp()
        #expect(!shell.palette.isOpen && shell.form === form)
        // However it is asked for.
        window.run("go-to-section")
        #expect(!shell.palette.isOpen && shell.form === form && !work.isExpectingText)
        #expect(window.window.firstResponder is FormGround && work.current?.positions["main"] == position)
        form?.close()
        window.run("go-to-section")
        #expect(shell.palette.isOpen)
    }

    // MARK: With the real reader

    /// The whole way: the key, the letters, Return, and back.
    @Test func goToASectionOfAPaper() async throws {
        let room = try await readingRoom(), window = room.window
        let work = room.work, palette = Shell.of(work).palette
        func page() -> Int? { work.current?.positions["main"]?.page }
        window.run("go-to-section")
        #expect(await room.eventually { palette.items.map(\.title) == ["Beginning", "Methods", "Study area", "End"] })
        #expect(palette.items.map(\.note) == ["1", "3", "4", "6"])
        palette.query = "study"
        #expect(await room.eventually { palette.items.first?.title == "Study area" })
        palette.choose(in: work)
        #expect(await room.eventually { page() == 3 })
        work.run("back")
        #expect(await room.eventually { page() == 0 })
    }

    /// Nobody runs a plain movement from the palette, so those come last, wherever the user is.
    @Test func movementsComeLastInAnEmptyPalette() async throws {
        let room = try await readingRoom(), window = room.window
        let work = room.work, palette = Shell.of(work).palette
        #expect(work.mode == .reader)
        window.run("palette")
        let ids = palette.items.compactMap { if case .command(let id) = $0.target { id } else { nil } }
        #expect(
            ids.prefix(8) == [
                "go-to-section", "begin-find", "add-pdf", "set-tags", "export-pdf", "open-through-library", "replace-pdf", "set-groups",
            ])
        // What takes something away or gives it another name is never next to them.
        let grave = ids.indices.filter { ids[$0].hasPrefix("remove-") || ids[$0].hasPrefix("rename-") }
        #expect(grave.count == 4 && grave.allSatisfy { $0 > 12 })
        let movements: Set = [
            "scroll-down", "scroll-up", "half-page-down", "half-page-up", "go-to-start", "go-to-end", "next-highlight",
            "previous-highlight",
            "next-match", "previous-match", "back", "forward",
        ]
        #expect(Set(ids.suffix(movements.count)) == movements)
        // Typing finds them as before.
        palette.query = "scroll d"
        #expect(await room.eventually { palette.items.first?.target == .command("scroll-down") })
        palette.close()

        let selecting = work.registry.commands.filter { $0.mode == .select && $0.id.hasPrefix("select-") && $0.id != "select-with-keys" }
        #expect(selecting.count == 8 && selecting.allSatisfy { $0.standing == .last })
    }
}

/// A room with the real reader and a paper of six pages in it.
@MainActor private func readingRoom() async throws -> Room {
    let room = try await Room(papers: 1, highlights: 0, showsPages: true)
    let words = String(repeating: "Towns grow along slow rivers and stop growing for a while. ", count: 60)
    let data = try SamplePDF.outlined(
        SamplePDF.make(pages: 6) { "Page \($0 + 1). \(words)" },
        [
            SampleSection("Beginning", page: 0), SampleSection("Methods", page: 2, inside: [SampleSection("Study area", page: 3)]),
            SampleSection("End", page: 5),
        ])
    try data.write(to: room.root.appending(path: "\(room.key(0))/main.pdf"))
    room.open(0)
    #expect(await room.eventually { room.work.registry.command("go-to-section")?.isAvailable(room.work) == true })
    return room
}
