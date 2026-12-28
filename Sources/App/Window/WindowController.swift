import AppKit
import Design
import Kit
import Library
import SwiftUI
import UniformTypeIdentifiers

/// Holds the window of one library together: its parts, the keyboard and the menus.
@MainActor final class WindowController: NSObject, NSWindowDelegate {
    let window: AppWindow
    let workspace: Workspace
    let catalogue: CatalogueController
    let centre: CentreController
    private let shell: Shell
    private let root: RootView
    private let panel = Region(Theme.card)
    private let settingsFile: SettingsFile?
    private let isVisible: Bool

    private var engine: KeyEngine
    /// Letters typed before the box for them is there.
    private var held: [NSEvent] = []
    /// Where the user was when they typed them.
    private var heldIn = Focus.reader
    private var watches: [Watch] = []
    private var settingsText = ""
    /// Why the file could not be read the last time.
    private var unreadSettings: String?
    private(set) var menu = NSMenu()
    private var isClosing = false
    /// Whether everything is saved, or the user can do without it.
    var mayClose: () async -> Bool = { true }
    /// Called whenever the menu was made anew.
    var menuChanged: (NSMenu) -> Void = { _ in }

    /// - Parameters:
    ///   - settingsFile: written only to make one when the user asks for it; nil for everything as usual.
    ///   - isVisible: false for a window that nobody sees, where nothing should take time to slide.
    init(workspace: Workspace, settingsFile: URL?, isVisible: Bool = true, size: NSSize = NSSize(width: 1280, height: 800)) {
        self.workspace = workspace
        self.settingsFile = settingsFile.map(SettingsFile.init)
        self.isVisible = isVisible
        shell = Shell.of(workspace)
        engine = KeyEngine(bindings: shell.keys.bindings)
        window = AppWindow(size: size)
        catalogue = CatalogueController(workspace: workspace)
        centre = CentreController(workspace: workspace)
        let left = GroundView(Theme.side)
        root = RootView(left: left, centre: centre.view, right: panel)
        super.init()

        let list = catalogue.view
        left.addSubview(list)
        left.arrange = { list.frame = $0 }
        let sections = NSHostingView(fixed: PanelView(workspace: workspace))
        panel.addSubview(sections)
        panel.arrange = { sections.frame = NSRect(x: 1, y: 0, width: Metrics.panelWidth - 1, height: $0.height) }
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.group)
        panel.setAccessibilityLabel("Notes on this paper")

        window.contentView = root
        window.delegate = self
        window.takesKey = { [weak self] in self?.take($0) ?? false }
        window.takesChord = { [weak self] in self?.takeChord($0) ?? false }
        window.clicked = { [weak self] in self?.engine.reset() }
        window.responderChanged = { [weak self] in self?.responderChanged() }
        centre.shownChanged = { [weak self] in self?.moveKeyboard() }
        window.takesFiles = { [weak self] in self?.takesFiles ?? false }
        window.heldOver = { [weak self] in self?.root.isUnderFile = $0 }
        window.dropped = { [weak self] in self?.drop($0, at: $1) }
        shell.pickPDF = { [weak self] in await self?.pickPDF() }
        shell.chosenPaper = { [weak self] in self?.catalogue.selectedPaper }
        workspace.takeHeldText = { [weak self] in self?.takeHeldText() ?? "" }
        workspace.confirm = { [weak self] question in
            guard let self else { return false }
            return await Asking.ask(question, over: window)
        }
        workspace.offer = { [weak self, weak workspace] choices in
            if let self, let workspace { shell.offer(choices, in: workspace) }
        }
        shell.editSettings = { [weak self] in await self?.editSettings() }
        // At once, or the window would come up in one look and change to another.
        if let file = self.settingsFile { use(settings: file.read()) }
        // With nothing in the file, that has not been done yet.
        if settingsText.isEmpty { useKeys() }
        watches = makeWatches()
        window.placeButtons()
        Task {
            // The Mac takes a while to get ready for the first text cursor of an app. Better now
            // than when the user wants to type, but not before the papers are on show.
            await workspace.catalogue.loaded()
            try? await Task.sleep(for: .milliseconds(100))
            NSTextInputContext(client: warmUp).invalidateCharacterCoordinates()
        }
    }
    private let warmUp = NSTextView()

    private func makeWatches() -> [Watch] {
        [
            Watch { [weak self] in
                guard let self else { return }
                let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                root.show(left: workspace.showsCatalogue, right: workspace.showsPanel, slides: isVisible && !reducesMotion)
            },
            Watch { [weak self] in
                guard let self else { return }
                show(form: shell.form, opening: shell.palette.isOpen ? shell.palette.openings : nil)
            },
            Watch { [weak self] in
                guard let self else { return }
                _ = (workspace.focus, workspace.shown, shell.palette.isOpen, shell.form == nil)
                moveKeyboard()
            },
            Watch { [weak self] in
                guard let self else { return }
                let summary = workspace.shown?.paper.flatMap(workspace.catalogue.summary)
                window.title = summary.map { $0.title.isEmpty ? "Carrel" : $0.title } ?? "Carrel"
                window.placeButtons()
            },
            Watch { [weak self] in
                guard let self else { return }
                let look = workspace.configuration[AppSettings.appearance].flatMap(NSAppearance.init(named:))
                window.appearance = look
                // Questions and the Mac's own panels are windows of their own.
                if isVisible { NSApplication.shared.appearance = look }
            },
            Watch { [weak self] in
                self?.showProblems()
            },
            Watch { [weak self] in
                guard let self else { return }
                shell.fetch.check(in: workspace)
            },
        ]
    }

    private var formOnShow: Form?
    /// Which opening of the palette is on show. One can follow the other without a pause.
    private var shownOpening: Int?

    private func show(form: Form?, opening: Int?) {
        guard form !== formOnShow || opening != shownOpening else { return }
        (formOnShow, shownOpening) = (form, opening)
        if let form {
            root.overlay = FormGround(form)
        } else if opening != nil {
            let hosting = NSHostingView(fixed: PaletteView(workspace: workspace, palette: shell.palette))
            root.overlay = hosting
        } else {
            root.overlay = nil
        }
        root.overlay?.layoutSubtreeIfNeeded()
        form?.showKeyboard()
    }

    /// Whether something is over the window that has the keyboard to itself.
    private var isCovered: Bool { shell.palette.isOpen || shell.form != nil }

    // MARK: Where the keyboard is

    private func region(_ focus: Focus) -> (whole: NSView, first: NSView) {
        switch focus {
        case .catalogue: (root.left, catalogue.list)
        case .reader: (centre.view, centre.responder)
        case .panel: (panel, panel)
        }
    }

    /// The view the user is in. A text field lends its typing to a view the window owns.
    private var responderView: NSView? {
        let responder = window.firstResponder
        if let text = responder as? NSTextView, text.isFieldEditor { return text.delegate as? NSView }
        return responder as? NSView
    }

    /// The Mac's own idea of what has the keyboard follows the workspace.
    private func moveKeyboard() {
        guard !isCovered else { return }
        let (whole, first) = region(workspace.focus)
        if let now = responderView, now.isDescendant(of: whole) { return }
        _ = window.makeFirstResponder(first)
    }

    /// And the other way round, when the user clicks.
    private func responderChanged() {
        // A text field that is taking over: its editor has the keyboard, but does not belong to it
        // yet. This is called once more when it does.
        if isTyping, responderView == nil { return }
        if !isCovered, let now = responderView {
            let focus: Focus? =
                now.isDescendant(of: root.left)
                ? .catalogue
                : now.isDescendant(of: centre.view)
                    ? .reader
                    : now.isDescendant(of: panel) ? .panel : nil
            if let focus, focus != workspace.focus { workspace.focus = focus }
            // The user has gone on, so whoever waited for the letters takes them now. Otherwise they
            // would go where the user is.
            if let focus, workspace.isExpectingText, !held.isEmpty, focus != heldIn { Watch.catchUp() }
        }
        guard isTyping, workspace.isExpectingText else { return }
        workspace.isExpectingText = false
        let keys = held
        held = []
        for key in keys {
            window.sendWaiting(key)
            // It may have closed the place, and then the next key is a command.
            if Key(event: key) == .escape { catchUp() }
        }
    }

    private var typing: NSTextView? {
        guard let text = window.firstResponder as? NSTextView, text.isEditable else { return nil }
        return text
    }
    private var isTyping: Bool { typing != nil }

    // MARK: Keys

    private func take(_ event: NSEvent) -> Bool {
        // What the last key or click did may not have reached everyone yet.
        catchUp()
        if isHeldReturn(event) { return true }
        if workspace.isExpectingText, !isTyping {
            // It ends the writing, so there is nothing more to wait for. The palette and forms close themselves.
            guard Key(event: event) == .escape, !isCovered else { return hold(event) }
            workspace.endWait()
            catchUp()
            return true
        }
        guard !isTyping, !event.modifierFlags.contains(.command) else { return false }
        if let form = shell.form {
            guard let key = Key(event: event), !form.take(key) else { return true }
            // For a field that is there now, or will be in a moment.
            return workspace.isExpectingText && hold(event)
        }
        return feed(event)
    }

    /// The press that opened a form, held a little long, must not also agree to it.
    private func isHeldReturn(_ event: NSEvent) -> Bool {
        event.isARepeat && shell.form != nil && Key(event: event)?.isReturn == true
    }

    private func takeChord(_ event: NSEvent) -> Bool {
        guard let key = Key(event: event), key.modifiers.contains(.command) else { return false }
        if isHeldReturn(event) { return true }
        // No command may act on what the form is about, or on what is under it.
        if let form = shell.form {
            if key.isReturn, key.modifiers == .command {
                if form.canSubmit { form.submit() }
                return true
            }
            guard key == Key("w", .command) else { return false }
            form.close()
            return true
        }
        // Without a tab, the key that closes one closes the window, as elsewhere on the Mac.
        if key == Key("w", .command), workspace.shown == nil {
            window.performClose(nil)
            return true
        }
        return !isTyping && feed(event)
    }

    private func feed(_ event: NSEvent) -> Bool {
        guard let key = Key(event: event) else { return false }
        let wasPending = engine.isPending
        switch engine.feed(key, mode: workspace.mode) {
        case .run(let id, let count):
            run(id, count: count)
            return true
        case .waiting: return true
        case .none: return wasPending && key == .escape
        }
    }

    /// Letters meant for a box that is about to appear must not be taken for commands.
    private func hold(_ event: NSEvent) -> Bool {
        held.append(event)
        heldIn = workspace.focus
        workspace.waitForText()
        return true
    }

    /// What the held keys would have written, up to the Escape that ends the writing. The keys
    /// after that were commands for a moment that has passed.
    private func takeHeldText() -> String {
        defer { held = [] }
        var text = ""
        for event in held {
            guard let key = Key(event: event), key != .escape else { break }
            let letters = event.characters ?? ""
            if letters == "\u{7F}" {
                text = String(text.dropLast())
            } else if letters == "\r" {
                text += "\n"
            }
            // The arrows and the like come as letters of a private range.
            else if key.modifiers.isDisjoint(with: [.control, .command]),
                letters.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) })
            {
                text += letters
            }
        }
        return text
    }

    /// Everything is in place before the next key.
    func run(_ id: String, count: Int? = nil) {
        workspace.run(id, count: count)
        catchUp()
    }

    func catchUp() {
        Watch.catchUp()
        moveKeyboard()
    }

    // MARK: Menus and settings

    @objc private func runItem(_ item: NSMenuItem) {
        guard !window.holdsKeys, let id = (item as? CommandItem)?.command else { return }
        // In a box of text, undo is about its letters.
        if let undo = typing?.undoManager, id == "undo" || id == "redo" {
            if id == "undo" { undo.undo() } else { undo.redo() }
            return
        }
        if shell.form == nil { run(id) }
    }

    private func useKeys() {
        let registry = workspace.registry
        let keys = KeyMap(commands: registry.commands, views: registry.views, user: workspace.configuration.keys)
        shell.keys = keys
        engine = KeyEngine(bindings: keys.bindings)
        menu = MenuBuilder.menu(for: workspace, keys: keys, target: self, action: #selector(runItem))
        menuChanged(menu)
        showProblems()
    }

    /// Again whenever the user comes back to the app, as they may have been changing them.
    func readSettings() async {
        guard let settingsFile else { return }
        var now = await settingsFile.readAway()
        if now.text?.isEmpty == true, !settingsText.isEmpty {
            // An editor may be saving it right now.
            try? await Task.sleep(for: .milliseconds(300))
            now = await settingsFile.readAway()
        }
        use(settings: now)
    }

    private func use(settings: SettingsFile.Contents) {
        let isNews = settings.problem != unreadSettings
        unreadSettings = settings.problem
        if let text = settings.text, text != settingsText { use(settings: text) } else if isNews { showProblems() }
    }

    private func use(settings text: String) {
        settingsText = text
        workspace.configuration = Configuration(text, settings: workspace.registry.settings)
        useKeys()
    }

    /// Opens the file, and makes it first if there is none.
    private func editSettings() async {
        guard let settingsFile else { return }
        let registry = workspace.registry
        let fresh = Configuration.template(settings: registry.settings, commands: registry.commands)
        if let problem = await settingsFile.make(with: fresh) {
            workspace.notice = "The settings file could not be made. \(problem)"
        } else if let problem = await shell.openInEditor(settingsFile.url) {
            workspace.notice = problem
        }
    }

    /// In the order of the file's lines.
    private var settingsProblems: [String] {
        let all = workspace.configuration.problems + shell.keys.problemsInFile
        let sorted = all.enumerated().sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }
        return shell.keys.problemsWithDefaults + [unreadSettings].compactMap(\.self) + sorted.map(\.element.description)
    }

    private func showProblems() {
        let problems = workspace.catalogue.problems + workspace.registry.problems + settingsProblems
        guard problems != shell.problems else { return }
        // What was put right and went wrong again is news.
        shell.dismissed.formIntersection(problems)
        shell.problems = problems
    }

    // MARK: Files

    private func pickPDF() async -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose a PDF. It is copied into the library, and the file itself stays where it is."
        panel.prompt = "Choose"
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }

    /// Another form is about something else, and what is in it is not finished.
    private var takesFiles: Bool {
        !window.holdsKeys && workspace.catalogue.isRead && (shell.form == nil || shell.form is AddPaper) && window.attachedSheet == nil
    }

    private func drop(_ files: [URL], at place: NSPoint) {
        // Whoever lets go of a file on the list of papers adds one to it, whatever paper is open.
        let isOnList = workspace.showsCatalogue && root.left.bounds.contains(root.left.convert(place, from: nil))
        PaperCommands.drop(files, asPaper: isOnList, in: workspace)
        catchUp()
        guard isVisible else { return }
        // The files came from another app, and the form is there to be typed in.
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    // MARK: The window

    /// Closes it for good. The Mac holds on to a window for a while, and through its views to the
    /// whole library.
    func letGo() {
        watches = []
        shell.dropForm()
        shell.fetch.stop()
        shell.downloads.stop()
        window.delegate = nil
        window.close()
        window.contentView = nil
    }

    /// Asks before the window goes, while there is still something to ask over.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isClosing else { return false }
        isClosing = true
        Task {
            if await mayClose() { window.close() }
            isClosing = false
        }
        return false
    }

    func windowDidResize(_ notification: Notification) { window.placeButtons() }
    func windowDidBecomeKey(_ notification: Notification) {
        window.placeButtons()
        Task { await readSettings() }
    }
    func windowDidResignKey(_ notification: Notification) { window.placeButtons() }
    func windowWillEnterFullScreen(_ notification: Notification) { centre.isFullScreen = true }
    func windowDidExitFullScreen(_ notification: Notification) {
        centre.isFullScreen = false
        window.placeButtons()
    }
}

extension WindowController: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let id = (item as? CommandItem)?.command else { return true }
        if let undo = typing?.undoManager, id == "undo" || id == "redo" { return id == "undo" ? undo.canUndo : undo.canRedo }
        return shell.form == nil && workspace.registry.command(id)?.isAvailable(workspace) == true
    }
}
