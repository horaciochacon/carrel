import AppKit
import Kit
import Library
import Support
import Testing

@testable import App

extension WindowController {
    /// Whether the window would close at once if its button were pressed.
    fileprivate var windowMayClose: Bool { window.delegate?.windowShouldClose?(window) ?? true }
}

extension AppTests {
    @Test func theFolderIsMadeOnlyAfterAgreeing() async throws {
        let place = try Place()
        let session = place.session()
        session.start()
        #expect(session.welcome != nil)
        #expect(session.controller == nil)
        #expect(place.remembered.library == nil)
        let library = place.folder.appending(path: "Papers", directoryHint: .isDirectory)
        #expect(!FileManager.default.fileExists(atPath: place.folder.path))
        #expect(await session.agree(to: library) == nil)
        #expect(FileManager.default.fileExists(atPath: library.path))
        #expect(session.welcome == nil)
        #expect(session.controller != nil)
        #expect(place.remembered.library?.path == library.path)
    }

    @Test func aFolderThatCannotBeMadeSaysSo() async throws {
        let place = try Place()
        try Data().write(to: place.folder)
        let session = place.session()
        session.start()
        #expect(await session.agree(to: place.folder.appending(path: "Papers")) != nil)
        #expect(place.remembered.library == nil)
        #expect(session.controller == nil)
    }

    @Test func tabsComeBackWhenTheFolderDoes() async throws {
        let place = try Place()
        try SampleLibrary.make(papers: 2, highlightsEach: 1, in: place.folder)
        place.remembered.library = place.folder
        let key = SampleLibrary.paper(1, highlights: 0).id
        do {
            let session = place.session()
            session.start()
            #expect(await eventually { session.controller?.workspace.saved() != nil })
            session.controller?.workspace.open(key)
            session.controller?.catchUp()
            #expect(await session.mayQuit())
        }
        #expect(place.remembered.recent == [key])
        let kept = place.remembered.workspace

        let away = place.folder.deletingLastPathComponent().appending(path: place.name + "-away")
        try FileManager.default.moveItem(at: place.folder, to: away)
        let session = place.session()
        session.start()
        try await Task.sleep(for: .milliseconds(200))
        session.saveNow()
        // Nothing is written over last time's tabs while they cannot be shown.
        #expect(place.remembered.workspace == kept)
        #expect(session.controller?.workspace.tabs.isEmpty == true)
        try FileManager.default.moveItem(at: away, to: place.folder)
        #expect(await eventually { session.controller?.workspace.currentPaper?.id == key })
    }

    @Test func closingWaitsForUnsavedWords() async throws {
        let place = try Place()
        try SampleLibrary.make(papers: 1, highlightsEach: 2, in: place.folder)
        place.remembered.library = place.folder
        let session = place.session()
        session.start()
        let controller = try #require(session.controller)
        let workspace = controller.workspace
        #expect(await eventually { workspace.saved() != nil })
        let answer = Answer()
        workspace.beforeClosing { "Words that cannot be saved." }
        workspace.confirm = { _ in
            answer.asked += 1
            return answer.isYes
        }
        var closed = 0
        let watch = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: controller.window, queue: nil
        ) { _ in MainActor.assumeIsolated { closed += 1 } }
        defer { NotificationCenter.default.removeObserver(watch) }

        // As its close button does.
        func close() { if controller.windowMayClose { controller.window.close() } }
        close()
        #expect(await eventually { answer.asked == 1 })
        #expect(closed == 0)
        answer.isYes = true
        close()
        #expect(await eventually { closed == 1 })
        #expect(answer.asked == 2)
        // Quitting comes after it, and does not ask what was just answered.
        #expect(await session.mayQuit())
        #expect(answer.asked == 2)
        #expect(session.responds(to: #selector(NSApplicationDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:))))
    }

    @Test func anotherLibraryWaitsForUnsavedWords() async throws {
        let place = try Place()
        try SampleLibrary.make(papers: 1, highlightsEach: 2, in: place.folder)
        place.remembered.library = place.folder
        let other = place.folder.appending(path: "Other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let session = place.session()
        session.start()
        let answer = Answer()
        let first = try #require(session.controller)
        #expect(await eventually { first.workspace.saved() != nil })
        first.workspace.beforeClosing { "Not saved: MINE" }
        first.workspace.confirm = {
            (answer.asked, answer.last) = (answer.asked + 1, $0)
            return answer.isYes
        }
        await session.change(to: other)
        #expect(session.controller === first && place.remembered.library?.path == place.folder.path)
        #expect(answer.last?.details.contains("MINE") == true && answer.last?.button == "Change Library")
        answer.isYes = true
        await session.change(to: other)
        #expect(session.controller !== first)
        // Its views are gone, and with them whatever they hold of the first library.
        #expect(first.window.contentView == nil)
        #expect(place.remembered.library?.lastPathComponent == "Other")
    }
}
