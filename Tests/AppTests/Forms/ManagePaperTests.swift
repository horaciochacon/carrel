import AppKit
import Kit
import Library
import Support
import Testing

@testable import App
@testable import PaperPanel
@testable import Reader

extension AppTests {
    @Test func aPDFGetsAnotherName() async throws {
        let room = try await Room()
        room.open(0)
        let form: NameForm = try await room.form("rename-pdf")
        #expect(room.field == "Main text" && form.focus == "name")
        room.press("  \r")
        #expect(room.shell.form != nil, "a blank name is none")
        form.text = ""
        try await room.settle()
        room.press("Preprint\r")
        #expect(await room.eventually { room.paper(room.key(0))?.parts.map(\.label) == ["Preprint"] && room.shell.form == nil })
        #expect(room.work.current?.part == "main")
    }

    @Test func aRemovedPDFGoesToTheTrashAfterAQuestion() async throws {
        let room = try await Room()
        let key = room.key(0)
        try await room.addAppendix(to: key)
        room.open(0)
        let form: Question = try await room.form("remove-pdf")
        #expect(form.mainTitle == "Move to Trash")
        room.press(Room.escape)
        #expect(room.shell.form == nil && room.trashed.isEmpty && room.paper(key)?.parts.count == 2)
        try await room.form("remove-pdf", as: Question.self)
        room.press(Room.tab + "\r")
        // The tab goes on to the PDF that is left.
        #expect(await room.eventually { room.work.current?.part == "appendix" && room.shell.form == nil })
        #expect(room.trashed == ["\(key) main highlights.md", "main.pdf"] && room.work.tabs.count == 1)
        #expect(room.paper(key)?.highlights.isEmpty == true)
        #expect(room.note(key).contains("On climate"), "thoughts stay in the note")
        // The last one leaves the tab with none.
        try await room.form("remove-pdf", as: Question.self)
        room.press("\r", .command)
        #expect(await room.eventually { room.paper(key)?.parts.isEmpty == true && room.work.current?.part == nil })
        #expect(room.work.registry.command("remove-pdf")?.isAvailable(room.work) == false)
    }

    @Test func aRemovedPaperLeavesNoTab() async throws {
        let room = try await Room()
        room.open(1)
        room.open(0)
        let key = room.key(0)
        // Words just typed are saved first.
        room.press("j")
        room.work.currentHighlight = "h1"
        room.press("iLast words")
        _ = await room.box()
        #expect(await room.eventually { room.thoughts.text(at: .init(paper: key, highlight: "h1")).contains("Last words") })
        room.press(Room.escape)
        try await room.form("remove-paper", as: Question.self)
        // The thought is counted as soon as it is in the file.
        try await room.settle()
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.paper(key) == nil && room.shell.form == nil })
        #expect(room.trashed == [key] && !room.folders.contains(key))
        #expect(room.work.tabs.map(\.paper) == [room.key(1)] && !room.shell.recent.contains(key))
        #expect(!room.work.undo.canUndo)
        let trashedNote = room.root.deletingLastPathComponent().appending(path: "\(room.root.lastPathComponent)-trash/\(key)/\(key).md")
        #expect(try String(contentsOf: trashedNote, encoding: .utf8).contains("Last words"))
    }

    @Test func aPaperIsDeletedFromTheCatalogue() async throws {
        let room = try await Room()
        room.open(0)
        let other = room.key(1)
        let table = try #require(room.views(CatalogueTable.self).first)
        let row = try #require(
            (0..<table.numberOfRows).last { row in
                table.view(atColumn: 0, row: row, makeIfNecessary: true) is PaperCell
                    && {
                        _ = table.menuAtRow(row); return room.shell.chosenPaper() == other
                    }()
            })
        let menu = try #require(table.menuAtRow(row))
        #expect(menu.items.first?.title == "Open in New Tab" && menu.items.last?.title == "Delete Paper…")
        #expect(table.menuAtRow(0) == nil, "a heading")
        menu.performActionForItem(at: menu.items.count - 1)
        // It is about the row, and not about the paper on show.
        let form = try #require(room.shell.form as? Question)
        #expect(form.title == "Delete This Paper?")
        room.press(Room.escape)
        room.press("dd")
        #expect(room.shell.form is Question)
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.paper(other) == nil && room.shell.form == nil })
        #expect(room.trashed == [other] && room.paper(room.key(0)) != nil)
    }

    /// One press of Return, held a little long, must not both open the question and answer it.
    @Test func aHeldReturnRemovesNothing() async throws {
        let room = try await Room()
        room.open(0)
        let key = room.key(0)
        room.press("k", .command)
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        room.press("delete paper")
        #expect(await room.eventually { room.shell.palette.isUpToDate })
        room.press("\r")
        for _ in 0..<5 { room.press("\r", isRepeat: true) }
        #expect(room.shell.form is Question)
        // Nor when the button that removes is chosen already, or with Command.
        room.press(Room.tab)
        for _ in 0..<3 { room.press("\r", isRepeat: true) }
        for _ in 0..<3 { room.press("\r", .command, isRepeat: true) }
        try await room.settle()
        #expect(room.shell.form?.isWorking == false && room.trashed.isEmpty && room.paper(key) != nil)
        // It starts where Return does no harm.
        room.press(Room.escape)
        try await room.form("remove-paper", as: Question.self)
        room.press("\r")
        #expect(room.shell.form == nil)
        try await room.settle()
        #expect(room.trashed.isEmpty && room.paper(key) != nil)
        // In the other forms too.
        let name: NameForm = try await room.form("rename-pdf")
        name.text = "Preprint"
        room.press("\r", isRepeat: true)
        #expect(room.shell.form === name && !name.isWorking)
    }

    /// What the user agreed to is what the form said.
    @Test func aRemovalCountsAgain() async throws {
        let room = try await Room()
        room.open(0)
        let key = room.key(0)
        for command in ["remove-pdf", "remove-paper"] {
            let form: Question = try await room.form(command)
            try await room.settle()
            let was = await room.work.store.paper(key)?.highlights ?? []
            let new = Highlight(
                id: "new\(command.count)", part: "main", page: 0, rects: [Rect(x: 1, y: 1, w: 9, h: 9)], start: nil, length: nil, colour: 1,
                text: "",
                created: Date(timeIntervalSinceReferenceDate: 1))
            try await room.work.store.setHighlights(was + [new], was: was, in: key)
            room.press(Room.tab + "\r")
            #expect(await room.eventually { form.problem?.contains("changed meanwhile") == true })
            #expect(room.trashed.isEmpty && !form.isWorking && form.words.contains { $0.contains("\(was.count + 1)") })
            form.close()
        }
        try await room.form("remove-pdf", as: Question.self)
        try await room.settle()
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.trashed.count == 2 })
    }

    /// Only what is about the paper that is gone.
    @Test func otherPapersCanStillBeUndone() async throws {
        let room = try await Room()
        let (one, two) = (room.key(0), room.key(1))
        room.open(1, highlight: "h1")
        #expect(room.paper(two)?.highlights.map(\.id).contains("h1") == true && room.paper(two)?.thoughts["h1"] == nil)
        _ = try await room.work.store.setThought("Mine", for: "h1", in: two, was: nil)
        #expect(await room.eventually { room.paper(two)?.thoughts["h1"] == "Mine" })
        room.work.confirm = { _ in true }
        await HighlightEdits.of(room.work).remove("h1", in: two)
        #expect(await room.eventually { room.paper(two)?.highlights.contains { $0.id == "h1" } == false })
        room.open(0, highlight: "h2")
        await HighlightEdits.of(room.work).remove("h2", in: one)
        #expect(await room.eventually { room.paper(one)?.highlights.contains { $0.id == "h2" } == false })
        try await room.form("remove-pdf", as: Question.self)
        try await room.settle()
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.paper(one)?.parts.isEmpty == true && room.shell.form == nil })
        #expect(room.work.undo.canUndo)
        room.work.undo.undo()
        #expect(await room.eventually { room.paper(two)?.thoughts["h1"] == "Mine" })
        #expect(room.paper(two)?.highlights.contains { $0.id == "h1" } == true && room.paper(one)?.highlights.isEmpty == true)
        #expect(!room.work.undo.canUndo)
    }

    /// Nothing is taken away, or comes back, in a paper that is out of sight.
    @Test func undoShowsThePaperItChanges() async throws {
        let room = try await Room()
        let (one, two) = (room.key(0), room.key(1))
        room.open(0, highlight: "h2")
        let page = try #require(room.paper(one)?.highlights.first { $0.id == "h2" }?.page)
        await HighlightEdits.of(room.work).remove("h2", in: one)
        #expect(await room.eventually { room.paper(one)?.highlights.contains { $0.id == "h2" } == false })
        room.open(1)
        room.work.undo.undo()
        #expect(room.work.shown?.paper == one && room.work.currentHighlight == "h2")
        #expect(room.work.current?.positions["main"]?.page == page)
        #expect(await room.eventually { room.paper(one)?.highlights.contains { $0.id == "h2" } == true })
        room.open(1)
        #expect(room.work.shown?.paper == two)
        room.work.undo.redo()
        #expect(room.work.shown?.paper == one && room.work.currentHighlight == nil)
        #expect(await room.eventually { room.paper(one)?.highlights.contains { $0.id == "h2" } == false })
        // Another PDF of the same paper is as far out of sight.
        try await room.addAppendix(to: one)
        room.work.open(one, part: "appendix")
        #expect(room.work.shown?.part == "appendix")
        room.work.undo.undo()
        #expect(room.work.shown?.part == "main" && room.work.currentHighlight == "h2")
        #expect(await room.eventually { room.paper(one)?.highlights.contains { $0.id == "h2" } == true })
    }

    @Test func aRenameCountsAgain() async throws {
        let room = try await Room()
        let (key, other) = (room.key(0), room.key(1))
        room.open(0)
        let form: RenameKey = try await room.form("rename-key")
        room.replaceField(with: "ana2020new")
        #expect(await room.eventually { form.links != nil })
        let before = try #require(form.links)
        let note = room.root.appending(path: "\(other)/\(other).md")
        try Data((room.note(other) + "\nSee [[\(key)]].\n").utf8).write(to: note)
        #expect(await room.eventually { room.note(other).contains(key) })
        room.press("\r")
        #expect(await room.eventually { form.problem?.contains("changed meanwhile") == true })
        #expect(form.links == before + 1 && room.folders.contains(key))
        room.press("\r")
        #expect(await room.eventually { room.work.shown?.paper == "ana2020new" })
    }

    @Test func aProgramThatHangsIsNotWaitedFor() async throws {
        let folder = try TemporaryFolder()
        func program(_ name: String, _ body: String) throws -> URL {
            let file = folder.url.appending(path: name)
            try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            return file
        }
        let start = ContinuousClock.now
        #expect(Outside.run(try program("slow", "exec sleep 20"), [], limit: 0.3)?.contains("did not answer") == true)
        // One that is done but left something running which still has its output.
        #expect(Outside.run(try program("leaves", "sleep 20 &\nexit 0"), [], limit: 30) == nil)
        #expect(ContinuousClock.now - start < .seconds(isOnSharedMac ? 15 : 2.5))
    }

    @Test func whatCannotBeRemovedSaysWhyAndStays() async throws {
        let room = try await Room()
        room.open(0)
        let key = room.key(0)
        try await room.form("remove-pdf", as: Question.self)
        room.lock(key, true)
        defer { room.lock(key, false) }
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.shell.form?.problem != nil })
        #expect(room.shell.form?.problem?.contains("read-only") == true && room.paper(key)?.parts.count == 1 && room.trashed.isEmpty)
        #expect(room.shell.form?.isWorking == false)
    }

    @Test func theCatalogueRowIsWhatCommandsAreAbout() async throws {
        let room = try await Room()
        room.open(0)
        room.work.focus = .catalogue
        room.window.catchUp()
        room.press("G")
        let chosen = try #require(room.window.catalogue.selectedPaper)
        #expect(chosen != room.key(0))
        room.press("Y")
        #expect(room.board.string(forType: .string) == "@\(chosen)")
        room.work.focus = .reader
        room.window.catchUp()
        room.press("Y")
        #expect(room.board.string(forType: .string) == "@\(room.key(0))")
    }

    @Test func groupsAreChosenWithKeys() async throws {
        let room = try await Room(papers: 7)
        // Papers 0, 3 and 6 are in Aim 1, 4 and 3.
        room.open(0)
        let key = room.key(0)
        let form: GroupsForm = try await room.form("set-groups")
        #expect(form.groups == ["Aim 1", "Aim 3", "Aim 4"] && form.chosen == ["Aim 1"] && form.focus == "groups")
        room.press("j k")
        #expect(form.chosen == ["Aim 1", "Aim 3"] && form.row == 0)
        room.press(" \tHeat\r")
        #expect(await room.eventually { room.paper(key)?.groups == ["Aim 3", "Heat"] && room.shell.form == nil })
        // A new one that is there already, but for its capitals, is the same.
        let new: GroupsForm = try await room.form("new-group")
        #expect(new.focus == "new" && room.hasKeyboard)
        room.press("aim 4\r")
        #expect(await room.eventually { room.paper(key)?.groups == ["Aim 3", "Heat", "Aim 4"] })
    }

    @Test func aRenameShowsTheLinksFirstAndTheTabFollows() async throws {
        let room = try await Room()
        let (key, other) = (room.key(0), room.key(1))
        let note = room.root.appending(path: "\(other)/\(other).md")
        try Data((room.note(other) + "\nSee [[\(key)]] and [[\(key)|this]].\n").utf8).write(to: note)
        room.open(1)
        room.open(0, highlight: "h1")
        room.open(2)
        room.work.current = room.work.tabs[1]
        room.work.current?.positions["main"] = PagePosition(page: 2, y: 100)
        room.window.catchUp()

        let form: RenameKey = try await room.form("rename-key")
        #expect(room.field == key && !form.canSubmit)
        room.press("bad key")
        #expect(await room.eventually { form.problem?.contains("cannot be a citation key") == true })
        #expect(!form.canSubmit)
        room.replaceField(with: other)
        #expect(await room.eventually { form.problem?.contains("already taken") == true })
        room.replaceField(with: "ana2020new")
        #expect(form.problem == nil)
        // Nothing happens before the user could see the number.
        room.press("\r")
        #expect(!form.isWorking && room.folders.contains(key))
        #expect(await room.eventually { form.links != nil })
        // The links of its thoughts, and its own line that says which paper the note is about.
        let own = room.note(key).components(separatedBy: key).count - 1
        #expect(form.links == own + 2)
        #expect(form.outcome.contains("\(own + 2) mentions") && form.outcome.contains("@\(key) are not changed"))
        room.press("\r")
        #expect(await room.eventually { room.shell.form == nil && room.work.shown?.paper == "ana2020new" })
        #expect(room.work.tabs.map(\.paper) == [other, "ana2020new", room.key(2)])
        #expect(room.work.current?.positions["main"] == PagePosition(page: 2, y: 100) && room.work.current?.part == "main")
        #expect(!room.folders.contains(key) && room.note(other).contains("[[ana2020new]]"))
        #expect(room.shell.recent.contains("ana2020new") && !room.shell.recent.contains(key))
    }

    @Test func nothingMovesWhileWordsAreNotSaved() async throws {
        let room = try await Room()
        room.open(0, highlight: "h1")
        let key = room.key(0)
        room.press("i")
        _ = await room.box()
        room.press("Unsaved")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: room.root.appending(path: "\(key)/\(key).md").path)
        room.lock(key, true)
        defer { room.lock(key, false) }
        room.press(Room.escape)
        let form: Question = try await room.form("remove-paper")
        room.press(Room.tab + "\r")
        #expect(await room.eventually { form.problem?.contains("not saved yet") == true })
        #expect(room.trashed.isEmpty && room.folders.contains(key) && form.problem?.contains("Unsaved") == true)
    }

    @Test func filesOpenInTheEditorAndFinder() async throws {
        let room = try await Room()
        room.open(0)
        let key = room.key(0)
        room.window.run("edit-reference")
        #expect(await room.eventually { room.edited.map(\.lastPathComponent) == ["entry.bib"] })
        room.editorSays = "\(key).md was not opened. The editor has unsaved changes."
        room.window.run("open-note")
        #expect(await room.eventually { room.edited.last?.lastPathComponent == "\(key).md" })
        #expect(await room.eventually { room.work.notice?.contains("unsaved changes") == true })
        room.window.run("reveal-paper")
        #expect(room.revealed.map(\.lastPathComponent) == [key])
        try FileManager.default.removeItem(at: room.root.appending(path: "\(key)/\(key).md"))
        #expect(await room.eventually { room.paper(key)?.note == .away })
        room.window.run("open-note")
        #expect(await room.eventually { room.work.notice?.contains("is not in its folder") == true })
        #expect(room.edited.count == 2)
    }

    @Test func aProgramThatFailsSaysWhy() async throws {
        let folder = try TemporaryFolder()
        let program = folder.url.appending(path: "show")
        try Data("#!/bin/sh\n[ \"$1 $2\" = \"--edit a b\" ] && exit 0\necho no pane >&2\nexit 1\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        #expect(Outside.run(program, ["--edit", "a b"]) == nil)
        #expect(Outside.run(program, ["--edit", "c"]) == "no pane")
        #expect(Outside.run(folder.url.appending(path: "absent"), []) != nil)
    }

    @Test func theUsersCommandOpensFiles() async throws {
        let words = Outside.words(of: "  show   --edit\tnow ")
        #expect(words?.program == "show" && words?.arguments == ["--edit", "now"])
        #expect(Outside.words(of: " ") == nil)

        let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { removeFolder(folder) }
        // Says what it was given, and does as the file is called.
        let program = folder.appending(path: "editor")
        try Data("#!/bin/sh\necho \"$@\" >\"$0.log\"\necho \"$2\" >&2\n[ \"$2\" = /good ]\n".utf8).write(to: program)
        #expect(Outside.program("editor", in: [folder.path]) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        #expect(Outside.program("editor", in: ["/nowhere", folder.path])?.path == program.path)
        #expect(Outside.program(program.path, in: [])?.path == program.path)
        #expect(Outside.program("~/no such program") == nil && Outside.program("sh")?.lastPathComponent == "sh")

        var usual: [String] = []
        func edit(_ path: String, with command: String, opens: Bool = true) async -> String? {
            await Outside.edit(URL(filePath: path), with: command) {
                usual.append($0.path)
                return opens
            }
        }
        let command = "\(program.path) --edit"
        #expect(await edit("/good", with: command) == nil && usual.isEmpty)
        #expect(try String(contentsOf: folder.appending(path: "editor.log"), encoding: .utf8) == "--edit /good\n")
        // One that failed is no reason not to see the file, unless words in it are not saved.
        #expect(await edit("/bad", with: command) == nil && usual == ["/bad"])
        #expect(await edit("/unsaved", with: command)?.contains("unsaved was not opened") == true && usual.count == 1)
        #expect(await edit("/note", with: "no-such-program-here -x")?.contains("no-such-program-here") == true && usual.last == "/note")
        #expect(await edit("/other", with: "") == nil && usual.last == "/other")
        #expect(await edit("/none", with: "", opens: false)?.contains("No app") == true)
    }

    @Test func whatIsWrongWithTheLibraryShowsWhileThePapersStay() async throws {
        let room = try await Room()
        #expect(room.shell.problems.isEmpty)
        let bib = room.root.appending(path: "library.bib")
        #expect(await room.eventually { FileManager.default.fileExists(atPath: bib.path) })
        try Data("% mine\n".utf8).write(to: bib)
        #expect(await room.eventually { room.shell.problems.contains { $0.contains("was not made by Carrel") } })
        #expect(NoticeBar.texts(in: room.work).contains { $0.contains("was not made by Carrel") })
        try FileManager.default.removeItem(at: bib)
        #expect(await room.eventually { room.shell.problems.isEmpty })
    }
}
