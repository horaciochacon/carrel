import AppKit
import Kit
import Library
import Sources
import SwiftUI

/// The running app: which library is open, and what has to be done before it may quit.
@MainActor final class Session: NSObject, NSApplicationDelegate {
    private let remembered: Remembered
    private let settingsFile: URL?
    private let isVisible: Bool
    private let zotero: URL
    private let features: [Feature]
    private let openPapers: OpenPapers?
    private(set) var controller: WindowController?
    private(set) var welcome: NSWindow?
    /// Links that came before there was a library to open them in.
    private var links: [PaperLink] = []
    /// Whether the window has closed, and what the user would lose was settled then.
    private var hasAnswered = false
    private var saving: Watch?
    private var saveTimer: Task<Void, Never>?
    private var restoring: Task<Void, Never>?

    /// - Parameters:
    ///   - isVisible: false in tests, where no window may come up.
    ///   - zotero: another folder in tests.
    ///   - openPapers: where PDFs come from when a paper is added; nil to ask nobody.
    init(
        remembered: Remembered, settingsFile: URL?, features: [Feature], isVisible: Bool = true, zotero: URL = Zotero.folder,
        openPapers: OpenPapers? = nil
    ) {
        self.remembered = remembered
        self.settingsFile = settingsFile
        self.features = features
        self.isVisible = isVisible
        self.zotero = zotero
        self.openPapers = openPapers
    }

    /// The library that is already being read, for `open`.
    private var early: (library: URL, workspace: Workspace)?

    /// Starts reading the library. Called before the Mac has made the app ready, which takes a
    /// good part of the time to launch and leaves most of the processor idle.
    func readEarly() {
        guard let library = remembered.library, refusal(of: library) == nil else { return }
        early = (library, Workspace(store: LibraryStore(root: library), features: features))
    }

    func applicationDidFinishLaunching(_ notification: Notification) { start() }

    func start() {
        // Without a menu there is no Command-Q.
        setMenu(MenuBuilder.menu(for: nil, keys: nil, target: self, action: #selector(NSObject.doesNotRecognizeSelector(_:))))
        if let library = remembered.library, refusal(of: library) == nil { open(library) } else { showWelcome() }
    }

    private func setMenu(_ menu: NSMenu) { if isVisible { NSApplication.shared.mainMenu = menu } }

    private func bringUp(_ window: NSWindow) {
        guard isVisible else { return }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    // MARK: The library

    private func showWelcome() {
        let window = AppWindow(size: NSSize(width: 860, height: 560))
        let view = Welcome(
            suggestion: Welcome.suggestedLibrary, agree: { [weak self] in await self?.agree(to: $0) },
            chooseOther: { [weak self] in await self?.pickFolder(over: self?.welcome) },
            // One that was chosen before this was looked at.
            problem: remembered.library.flatMap(refusal))
        let hosting = NSHostingView(rootView: view)
        hosting.safeAreaRegions = []
        window.contentView = hosting
        window.placeButtons()
        window.center()
        welcome = window
        bringUp(window)
    }

    /// The one place that makes the library folder.
    /// - Returns: why it could not be made.
    func agree(to folder: URL) async -> String? {
        if let problem = refusal(of: folder) { return problem }
        if let problem = await Self.make(folder) { return problem }
        remembered.library = folder
        open(folder)
        welcome?.close()
        welcome = nil
        return nil
    }

    /// Why a folder cannot be the library. The app writes to its library, and never to Zotero's folder.
    private func refusal(of folder: URL) -> String? {
        guard Zotero.holds(folder, zotero: zotero) else { return nil }
        return "This folder is in Zotero's own, where Carrel never writes. Choose another one."
    }

    @concurrent nonisolated private static func make(_ folder: URL) async -> String? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // One that is there may still be closed to the app.
            _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            return nil
        } catch {
            if case .notAllowed(let path) = LibraryError.reaching(folder, error) {
                return LibraryError.notAllowed(path).localizedDescription
            }
            return "The folder could not be made. \(error.localizedDescription)"
        }
    }

    private func pickFolder(over window: NSWindow?) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose the folder that holds your papers."
        panel.prompt = "Use This Folder"
        guard let window else { return nil }
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }

    private func open(_ library: URL) {
        let read = early?.library == library ? early?.workspace : nil
        early = nil
        let workspace = read ?? Workspace(store: LibraryStore(root: library), features: features)
        let controller = WindowController(workspace: workspace, settingsFile: settingsFile, isVisible: isVisible)
        self.controller = controller
        let shell = Shell.of(workspace)
        shell.recent = remembered.recent
        shell.fetch.source = openPapers
        if openPapers != nil {
            shell.fetch.converter = WordConverter.installed
            shell.downloads.folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        }
        shell.chooseFolder = { [weak self] in
            Task { if let folder = await self?.pickFolder(over: self?.controller?.window) { await self?.change(to: folder) } }
        }
        controller.mayClose = { [weak self] in
            guard let self, await mayQuit() else { return false }
            hasAnswered = true
            return true
        }
        setMenu(controller.menu)
        controller.menuChanged = { [weak self] in self?.setMenu($0) }
        controller.window.center()
        if isVisible { controller.window.setFrameAutosaveName("Library") }
        restoring = Task { [remembered, weak workspace] in
            let data = remembered.workspace
            while let now = workspace, await !now.restore(from: data) {
                // The folder is out of reach. Until it is back, last time's tabs have to be kept.
                let catalogue = now.catalogue
                for await isRead in Observations({ catalogue.isRead }) where isRead { break }
                if Task.isCancelled { return }
            }
        }
        saving = Watch { [weak self, weak workspace] in
            guard let workspace else { return }
            _ = (workspace.tabs, workspace.current, workspace.showsCatalogue, workspace.showsPanel, workspace.catalogue.isRead)
            self?.saveSoon()
        }
        links.forEach { $0.open(in: workspace) }
        links = []
        bringUp(controller.window)
    }

    private var isChanging = false

    /// Goes to another library, in the same way as quitting. Nothing goes on in the old one.
    func change(to folder: URL) async {
        guard !isChanging, !isSame(folder, remembered.library) else { return }
        isChanging = true
        defer { isChanging = false }
        if let problem = refusal(of: folder) {
            controller?.workspace.notice = problem
            return
        }
        guard await mayLeave("Change the library and lose this?", button: "Change Library") else { return }
        restoring?.cancel()
        saving = nil
        saveTimer?.cancel()
        saveTimer = nil
        let before = controller
        await before?.workspace.store.close()
        remembered.library = folder
        remembered.workspace = Data()
        remembered.recent = []
        open(folder)
        // Only now, as the app quits with its last window.
        before?.letGo()
    }

    private func isSame(_ folder: URL, _ other: URL?) -> Bool {
        other.map { folder.isInside($0) && $0.isInside(folder) } ?? false
    }

    // MARK: Keeping the tabs

    private func saveSoon() {
        guard saveTimer == nil else { return }
        saveTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTimer?.cancel()
        saveTimer = nil
        guard let workspace = controller?.workspace, let data = workspace.saved() else { return }
        remembered.workspace = data
        remembered.recent = Shell.of(workspace).recent
    }

    // MARK: The app

    func application(_ application: NSApplication, open urls: [URL]) {
        for link in urls.compactMap(PaperLink.init) {
            if let workspace = controller?.workspace { link.open(in: workspace) } else { links.append(link) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// The Dock brings the window back, also one that was closed while the app went on.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, let window = controller?.window ?? welcome else { return true }
        hasAnswered = false
        controller?.window.holdsKeys = false
        bringUp(window)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard controller != nil else { return .terminateNow }
        Task { sender.reply(toApplicationShouldTerminate: await mayQuit()) }
        return .terminateLater
    }

    func mayQuit() async -> Bool { hasAnswered ? true : await mayLeave("Quit and lose this?", button: "Quit") }

    /// Waits for everything that is under way, such as words that go to their file, a form that is
    /// adding a paper, or an export. Asks once about all that cannot be saved.
    private func mayLeave(_ question: String, button: String) async -> Bool {
        guard let workspace = controller?.workspace else { return true }
        // Now, as the Mac may not wait for the rest.
        saveNow()
        let shell = Shell.of(workspace)
        var form = await shell.formIsDone()
        var lost = await workspace.leave()
        // One that was begun during that wait, and what it may have begun itself.
        while let late = await shell.formIsDone() {
            form = late
            lost += await workspace.leave()
        }
        // Once more with the keyboard held, for what was typed while the others had their turn. Only
        // this tells what is not saved, as it may have been a moment ago and be saved by now.
        let window = controller?.window
        window?.holdsKeys = true
        var stays = true
        defer { if stays { window?.holdsKeys = false } }
        lost += await workspace.finish().filter { !lost.contains($0) }
        // A field of a form may still be on its way, with letters waiting for it.
        for _ in 0..<25 where shell.form != nil && workspace.isExpectingText { try? await Task.sleep(for: .milliseconds(10)) }
        // What is still open in a form would be lost with the window.
        if let words = shell.unfinished(after: form) { lost.append(words) }
        // The form may have opened a paper.
        saveNow()
        if lost.isEmpty {
            stays = false
        } else {
            stays = await !workspace.confirm(LossQuestion(question, details: lost.joined(separator: "\n\n"), button: button))
        }
        // A PDF that has come goes into its folder whole.
        if !stays {
            shell.downloads.end()
            await shell.fetch.end()
        }
        return !stays
    }
}
