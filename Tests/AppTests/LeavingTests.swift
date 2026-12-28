import AppKit
import Kit
import Library
import Support
import Testing

@testable import App
@testable import Reader

/// What happens to what is under way, or half filled in, when the app quits or goes to another library.
extension AppTests {
    // MARK: Forms

    @Test func quittingAsksAboutAnOpenForm() async throws {
        let place = try Place()
        let session = try await place.opened()
        let workspace = try #require(session.controller?.workspace)
        let answer = Answer()
        workspace.confirm = {
            (answer.asked, answer.last) = (answer.asked + 1, $0)
            return answer.isYes
        }
        let shell = Shell.of(workspace)
        // Nothing is in it yet.
        let form = AddPaper(in: workspace)
        shell.show(form, in: workspace)
        #expect(await session.mayQuit() && answer.asked == 0)
        form.write(title: "A title nobody else has")
        #expect(await session.mayQuit() == false)
        #expect(answer.asked == 1 && answer.last?.button == "Quit" && answer.last?.details.contains("A title nobody else has") == true)
        #expect(shell.form === form && form.details.title == "A title nobody else has", "it stays as it was")
        answer.isYes = true
        #expect(await session.mayQuit())
        form.close()

        // In the other forms too.
        let key = try #require(workspace.catalogue.papers.first?.id)
        let rename = RenameKey(of: key, in: workspace), groups = GroupsForm(key, isNew: true, in: workspace)
        let name = NameForm("Rename This PDF", "", name: "Name", text: "Main text", in: workspace) { _ in }
        #expect(rename.unfinished == nil && groups.unfinished == nil && name.unfinished == nil)
        rename.write("xu2020new")
        groups.new = "Heat"
        name.text = "Preprint"
        #expect(rename.unfinished != nil && groups.unfinished != nil && name.unfinished != nil)
        rename.stop()
    }

    @Test func quittingWaitsForAFormThatIsWorking() async throws {
        let place = try Place()
        let session = try await place.opened()
        let workspace = try #require(session.controller?.workspace)
        workspace.confirm = { _ in
            Issue.record("nothing is lost")
            return false
        }
        let shell = Shell.of(workspace)
        let form = Form("Slow", in: workspace)
        shell.show(form, in: workspace)
        let gate = Answer()
        form.work { while !gate.isYes { try await Task.sleep(for: .milliseconds(5)) } }
        let quitting = Task { await session.mayQuit() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(form.isWorking && shell.form === form)
        gate.isYes = true
        #expect(await quitting.value)
        #expect(shell.form == nil)

        // One that fails is not passed over.
        let failing = Form("Move", in: workspace)
        shell.show(failing, in: workspace)
        failing.work {
            try await Task.sleep(for: .milliseconds(50))
            throw Refusal("The disk is full.")
        }
        var details = ""
        workspace.confirm = {
            details = $0.details
            return false
        }
        #expect(await session.mayQuit() == false)
        #expect(details.contains("“Move”") && details.contains("The disk is full."))
    }

    /// While an export is waited for, the window still takes keys.
    @Test func quittingWaitsForAFormBegunMeanwhile() async throws {
        let place = try Place()
        let session = try await place.opened()
        let workspace = try #require(session.controller?.workspace)
        let shell = Shell.of(workspace)
        var details = ""
        workspace.confirm = {
            details = $0.details
            return false
        }
        var isDone = false
        workspace.beforeLeaving { [weak workspace] in
            guard let workspace, !isDone, shell.form == nil else { return nil }
            let form = Form("Late", in: workspace)
            shell.show(form, in: workspace)
            form.work {
                try await Task.sleep(for: .milliseconds(100))
                isDone = true
            }
            return "The copy was not saved."
        }
        #expect(await session.mayQuit() == false)
        #expect(isDone && shell.form == nil)
        #expect(details == "The copy was not saved.")
    }

    // MARK: Exports

    @Test(arguments: [true, false]) func quittingWaitsForAnExport(works: Bool) async throws {
        let room = try await Room(showsPages: true)
        room.open(0, highlight: "h0")
        let reader = try await room.pages()
        let copy = room.root.appending(path: works ? ".copy.pdf" : "nowhere/copy.pdf")
        let gate = Answer()
        Exports.of(room.work).beforeExporting = { while !gate.isYes { try? await Task.sleep(for: .milliseconds(5)) } }
        reader.askWhere = { _, _ in copy }
        reader.exportPDF()
        #expect(await room.eventually { !Exports.of(room.work).files.isEmpty })
        // A form that moves something does not wait for it.
        try await room.work.settle()
        var lost: [String]?
        let leaving = Task { lost = await room.work.leave() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(lost == nil && !FileManager.default.fileExists(atPath: copy.path))
        #expect(room.work.notice?.contains("waits") == true)
        gate.isYes = true
        await leaving.value
        #expect(FileManager.default.fileExists(atPath: copy.path) == works)
        #expect(lost?.count == (works ? 0 : 1))
        #expect(room.work.notice?.contains("waits") != true)
    }

    // MARK: Questions

    /// Return is what a hand presses without thinking.
    @Test func noKeyPressedInAHurryLosesAnything() throws {
        let question = LossQuestion("Quit and lose this?", details: String(repeating: "Many words. ", count: 400), button: "Quit")
        let alert = Asking.alert(for: question)
        alert.layout()
        #expect(alert.buttons.map(\.title) == ["Quit", "Cancel"] && alert.messageText == "Quit and lose this?")
        #expect(alert.informativeText.count < 800 && alert.informativeText.hasPrefix("Many words."))
        #expect(alert.window.initialFirstResponder === alert.buttons[1])
        for letter in ["\r", Room.escape] {
            let pressed = Pressed()
            for button in alert.buttons { (button.target, button.action) = (pressed, #selector(Pressed.press)) }
            let event = try #require(NSEvent.key(letter, in: alert.window.windowNumber))
            #expect(alert.window.performKeyEquivalent(with: event))
            #expect(pressed.titles == ["Cancel"])
        }
    }

    // MARK: Another library

    @Test func aCommandLeadsToAnotherLibrary() async throws {
        let place = try Place()
        let session = try await place.opened()
        let workspace = try #require(session.controller?.workspace)
        let item = try #require(session.controller?.menu.commands.first { $0.command == "choose-library" })
        #expect(item.title == "Choose Library Folder…" && item.menu?.title == "File")
        var chosen = 0
        Shell.of(workspace).chooseFolder = { chosen += 1 }
        workspace.run("choose-library")
        #expect(chosen == 1)
    }

    /// The old library is let go, and nothing is written to it later.
    @Test func theOldLibraryIsLetGo() async throws {
        let place = try Place()
        let session = try await place.opened(papers: 2)
        let other = try place.subfolder("Other")
        let store = try #require(session.controller?.workspace.store)
        weak let workspace = session.controller?.workspace
        weak let window = session.controller
        let key = try #require(session.controller?.workspace.catalogue.papers.first?.id)
        let marks = try #require(session.controller?.workspace.catalogue.papers.first?.highlights)
        // The one that is there is not another one.
        await session.change(to: URL(filePath: place.folder.path.uppercased()))
        #expect(session.controller === window && place.remembered.library?.path == place.folder.path)
        // library.bib follows a change after a moment, and that must not be too late.
        let entry = place.folder.appending(path: "\(key)/entry.bib")
        try Data(
            String(contentsOf: entry, encoding: .utf8).replacing("title", with: "note = {LAST CHANGE},\n  title", maxReplacements: 1).utf8
        ).write(to: entry)
        #expect(await eventually { session.controller?.workspace.catalogue.paper(key)?.reference.fields["note"] == "LAST CHANGE" })
        await session.change(to: other)
        #expect(session.controller !== window && place.remembered.library?.lastPathComponent == "Other")
        #expect(try String(contentsOf: place.folder.appending(path: "library.bib"), encoding: .utf8).contains("LAST CHANGE"))
        #expect(await eventually { workspace == nil && window == nil })
        await #expect(throws: LibraryError.closed) { try await store.setThought("late", for: marks[0].id, in: key, was: nil) }
        await #expect(throws: LibraryError.closed) { try await store.setHighlights([], was: marks, in: key) }
        await #expect(throws: LibraryError.closed) {
            _ = try await store.add(Reference(type: "misc", key: "late2020", fields: ["title": "Late"]), pdf: nil)
        }
        await #expect(throws: LibraryError.closed) { try await store.remove(key) }
        try FileManager.default.removeItem(at: place.folder.appending(path: "library.bib"))
        try await Task.sleep(for: .milliseconds(700))
        #expect(!FileManager.default.fileExists(atPath: place.folder.appending(path: "library.bib").path))
    }

    /// Also one that was never there, for which the app is still looking.
    @Test func aLibraryOutOfReachIsLetGoToo() async throws {
        let place = try Place()
        let other = try place.subfolder("Other")
        place.remembered.library = place.folder.appending(path: "gone")
        let session = place.session()
        session.start()
        weak let workspace = session.controller?.workspace
        await session.controller?.workspace.catalogue.loaded()
        await session.change(to: other)
        #expect(session.controller?.workspace !== workspace)
        #expect(await eventually { workspace == nil })
    }

    @Test func aFormWithWordsHoldsUpTheChange() async throws {
        let place = try Place()
        let session = try await place.opened()
        let other = try place.subfolder("Other")
        let first = try #require(session.controller)
        let form = AddPaper(in: first.workspace)
        Shell.of(first.workspace).show(form, in: first.workspace)
        form.write(title: "Half written")
        var asked = 0
        first.workspace.confirm = { _ in
            asked += 1
            return false
        }
        await session.change(to: other)
        #expect(asked == 1 && session.controller === first && Shell.of(first.workspace).form === form)
    }

    // MARK: Folders that cannot be a library

    @Test func zoterosFolderIsNoLibrary() async throws {
        let place = try Place()
        let inside = try place.subfolder("Zotero/Papers")
        let session = place.session()
        session.start()
        #expect(await session.agree(to: inside)?.contains("Zotero") == true)
        #expect(await session.agree(to: place.folder.appending(path: "zotero/new"))?.contains("Zotero") == true)
        #expect(place.remembered.library == nil && !FileManager.default.fileExists(atPath: place.folder.appending(path: "Zotero/new").path))
        // One that was chosen before is not opened either.
        place.remembered.library = inside
        let second = place.session()
        second.readEarly()
        second.start()
        #expect(second.controller == nil && second.welcome != nil)
        // Nor is it possible to go there from another.
        let good = try place.subfolder("Papers")
        #expect(await second.agree(to: good) == nil)
        await second.change(to: inside)
        #expect(second.controller?.workspace.notice?.contains("Zotero") == true && place.remembered.library?.path == good.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inside.path).isEmpty)
    }

    @Test func aFolderThatIsClosedToTheAppSaysWhereToAllowIt() async throws {
        let place = try Place()
        let closed = try place.subfolder("Closed")
        func mode(_ mode: Int) throws { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: closed.path) }
        try mode(0)
        defer { try? mode(0o755) }
        let session = place.session()
        session.start()
        #expect(await session.agree(to: closed)?.contains("Files and Folders") == true)
        place.remembered.library = closed
        let second = place.session()
        second.start()
        let workspace = try #require(second.controller?.workspace)
        #expect(
            await eventually {
                workspace.catalogue.problems.contains { $0.contains("System Settings") && $0.contains("Files and Folders") }
            })
        // It comes by itself once it is allowed.
        try mode(0o755)
        #expect(await eventually { workspace.catalogue.isRead && workspace.catalogue.problems.isEmpty })
    }
}

@MainActor private final class Pressed: NSObject {
    var titles: [String] = []
    @objc func press(_ sender: NSButton) { titles.append(sender.title) }
}
