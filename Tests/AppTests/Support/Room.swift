import AppKit
import Foundation
import Library
import Sources
import Support
import Synchronization
import Testing

@testable import App
@testable import Kit
@testable import PaperPanel
@testable import Reader

/// One after the other: they all need the main thread, and some look at the clock.
@Suite(.serialized) @MainActor struct AppTests {}

/// The whole window over a made-up library, never on the screen. Its folder goes with it.
@MainActor final class Room {
    let root: URL
    let window: WindowController
    var work: Workspace { window.workspace }
    var shell: Shell { Shell.of(work) }
    var thoughts: Thoughts { Thoughts.of(work) }
    let reader = FakeReader()
    let registry: FakeRegistry
    /// What was asked of other programs.
    private(set) var edited: [URL] = []
    private(set) var revealed: [URL] = []
    /// What the user chooses in the Mac's panel.
    var picks: URL?
    let board = NSPasteboard.withUniqueName()
    /// The one that shows the pages, in a room made for it.
    var realReader: ReaderController? { work.reader as? ReaderController }

    static let xu = "xu2020niche"

    /// - Parameters:
    ///   - settings: what the user's config.toml says.
    ///   - registry: what doi.org would say; without one, asking it fails the test.
    ///   - showsPages: with the real reader, which takes longer than the stand-in.
    init(
        papers: Int = 3, highlights: Int = 6, isEmpty: Bool = false, features more: [Feature] = [], settings: String? = nil,
        registry: FakeRegistry = FakeRegistry(), showsPages: Bool = false
    ) async throws {
        self.registry = registry
        root = try SampleLibrary.make(papers: papers, highlightsEach: highlights)
        let xu = Reference(
            type: "article", key: Self.xu,
            fields: ["author": "Xu, Chi and Kohler, Tim and Lenton, Tim", "title": "Future of the human climate niche", "date": "2020"])
        let store = LibraryStore(root: root)
        if !isEmpty {
            _ = await store.load()
            _ = try await store.add(xu, pdf: nil)
        }
        window = try await Self.window(of: root, reader: showsPages ? nil : reader, more: more, settings: settings, registry: registry)
        shell.pasteboard = board
        shell.pickPDF = { [weak self] in self?.picks }
        shell.reveal = { [weak self] in self?.revealed.append($0) }
        shell.openInEditor = { [weak self] in
            self?.edited.append($0)
            return self?.editorSays
        }
        try await settle()
    }

    static func window(
        of root: URL, reader: FakeReader?, more: [Feature] = [], settings: String? = nil, registry: FakeRegistry = FakeRegistry(),
        saved: Data = Data()
    ) async throws -> WindowController {
        var file: URL?
        if let settings {
            file = root.appending(path: "config.toml")
            try Data(settings.utf8).write(to: file!)  // Set on the line above.
        }
        let own = features.map { feature in
            var feature = reader.map { stand($0, in: feature) } ?? feature
            // Never the real registry.
            if !feature.sources.isEmpty {
                feature.sources = [PDFSource(registry: registry.registry), DOISource(registry: registry.registry)]
            }
            return feature
        }
        let trash = trash(of: root)
        let store = LibraryStore(root: root) { file in
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file, to: trash.appending(path: file.lastPathComponent))
        }
        let workspace = Workspace(store: store, features: own + more)
        let window = WindowController(workspace: workspace, settingsFile: file, isVisible: false)
        await workspace.restore(from: saved)
        return window
    }

    /// The same feature, with a stand-in for the view that shows a paper. Its commands stay.
    private static func stand(_ reader: FakeReader, in feature: Feature) -> Feature {
        var feature = feature
        feature.views = feature.views.map { view in
            guard view.id == WorkspaceTab.reader else { return view }
            return WorkspaceView(id: view.id, title: view.title, mode: view.mode) { _, workspace in FakeReaderController(reader, workspace)
            }
        }
        return feature
    }

    isolated deinit {
        board.releaseGlobally()
        removeFolder(root)
        removeFolder(Self.trash(of: root))
    }

    /// Stands in for the Mac's own.
    nonisolated private static func trash(of root: URL) -> URL {
        root.deletingLastPathComponent().appending(path: root.lastPathComponent + "-trash")
    }
    var trashed: [String] { (try? FileManager.default.contentsOfDirectory(atPath: Self.trash(of: root).path))?.sorted() ?? [] }

    /// A paper of the sample, by its number.
    func key(_ number: Int) -> String { SampleLibrary.paper(number, highlights: 0).id }

    /// What the paper's note holds on disk.
    func note(_ key: String) -> String {
        (try? String(contentsOf: root.appending(path: "\(key)/\(key).md"), encoding: .utf8)) ?? ""
    }

    func open(_ number: Int, highlight: String? = nil) {
        work.open(key(number), highlight: highlight)
        window.catchUp()
        window.window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Changes what the paper's note says, the way another app would.
    func changeOutside(_ key: String, _ old: String, to new: String) throws {
        let text = note(key)
        try #require(text.contains(old))
        try text.replacingOccurrences(of: old, with: new).write(
            to: root.appending(path: "\(key)/\(key).md"), atomically: true, encoding: .utf8)
    }

    /// Nothing in the paper's folder can be written until this is undone.
    func lock(_ key: String, _ isLocked: Bool = true) {
        try? FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o500 : 0o700], ofItemAtPath: root.appending(path: key).path)
    }

    /// Saves a highlight as the reader does, a moment after it was made.
    func addHighlight(_ id: String, to key: String, start: Int = 5000) async throws {
        let old = try #require(paper(key)?.highlights)
        let new = Highlight(id: id, part: "main", page: 2, rects: [], start: start, length: 4, colour: 1, text: "just now", created: .now)
        try await work.store.setHighlights(old + [new], was: old, in: key)
    }

    func removeHighlight(_ id: String, from key: String) async throws {
        let old = try #require(paper(key)?.highlights)
        try await work.store.setHighlights(old.filter { $0.id != id }, was: old, in: key)
    }

    func addAppendix(to key: String) async throws {
        let file = root.appending(path: "appendix source.pdf")
        try SamplePDF.make(pages: 5) { _ in "More" }.write(to: file)
        _ = try await work.store.addPDF(file, label: "Appendix", to: key)
        #expect(await eventually { self.work.catalogue.paper(key)?.parts.count == 2 })
    }

    /// Why the editor does not open what it is given.
    var editorSays: String?

    // MARK: The keyboard

    /// Real key presses, sent the way the Mac sends them.
    /// - Parameter isRepeat: as they come while a key is held down.
    func press(_ keys: String, _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        for character in keys {
            guard let event = NSEvent.key(String(character), modifiers, isRepeat: isRepeat, in: window.window.windowNumber) else {
                continue
            }
            if modifiers == [.command, .shift], character == "F" {
                // Menus know a capital letter only from the keyboard itself. This is sent nowhere else.
                let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: 3, keyDown: true)
                key?.flags = [.maskCommand, .maskShift]
                guard let real = key.flatMap(NSEvent.init(cgEvent:)) else { continue }
                _ = window.window.performKeyEquivalent(with: real) || window.menu.performKeyEquivalent(with: real)
                continue
            }
            if modifiers.contains(.command),
                window.window.performKeyEquivalent(with: event) || window.menu.performKeyEquivalent(with: event)
            {
                continue
            }
            window.window.sendEvent(event)
        }
    }

    static let escape = "\u{1B}"

    /// The box of the thought being written, once it has the keyboard.
    func box() async -> ThoughtBox? {
        _ = await eventually { self.window.window.firstResponder is ThoughtBox }
        return window.window.firstResponder as? ThoughtBox
    }

    // MARK: Waiting

    func settle() async throws {
        for _ in 0..<4 {
            window.catchUp()
            window.window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func eventually(within time: Duration = .seconds(20), _ holds: () -> Bool) async -> Bool {
        await Support.eventually(within: time) {
            window.window.contentView?.layoutSubtreeIfNeeded()
            return holds()
        }
    }

    /// All views of a kind in the window, for what cannot be told from the workspace.
    func views<View: NSView>(_ kind: View.Type) -> [View] {
        func inside(_ view: NSView) -> [View] { ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap(inside) }
        return window.window.contentView.map(inside) ?? []
    }
}

/// Answers for the DOIs it knows as doi.org would, and fails the test when nobody said that it may be asked.
final class FakeRegistry: Sendable {
    struct Record { var title: String, family: String, year: Int }
    private struct State {
        var isOffline = false
        var isWaiting = false
        var asked: [String] = []
    }
    private let state = Mutex(State())
    private let records: [String: Record]?

    init(_ records: [String: Record]? = nil) { self.records = records }

    var isOffline: Bool {
        get { state.withLock(\.isOffline) }
        set { state.withLock { $0.isOffline = newValue } }
    }
    /// Answers only once this is false again.
    var isWaiting: Bool {
        get { state.withLock(\.isWaiting) }
        set { state.withLock { $0.isWaiting = newValue } }
    }
    /// The DOIs that were asked for.
    var asked: [String] { state.withLock(\.asked) }

    var registry: Registry {
        Registry { [self] request in
            guard let records else {
                Issue.record("the registry was asked")
                throw URLError(.badURL)
            }
            let url = try #require(request.url)
            let isAgency = url.path.hasPrefix("/doiRA/")
            let doi = String(url.path.dropFirst(isAgency ? 7 : 1))
            if isAgency { state.withLock { $0.asked.append(doi) } }
            // To the end even when cancelled, as an answer can come at any moment.
            while isWaiting { try? await Task.sleep(for: .milliseconds(5)) }
            if isOffline { throw URLError(.notConnectedToInternet) }
            let record = records[doi]
            let response = try HTTPURLResponse.to(url, status: record == nil && !isAgency ? 404 : 200)
            let agency = record == nil ? #"[{"DOI":"x"}]"# : #"[{"RA":"Crossref"}]"#
            let paper = record.map {
                #"{"type":"journal-article","DOI":"\#(doi)","title":"\#($0.title)","author":[{"family":"\#($0.family)","given":"Ana"}],"container-title":"Cities","issued":{"date-parts":[[\#($0.year),5]]}}"#
            }
            return (Data((isAgency ? agency : paper ?? "").utf8), response)
        }
    }
}

/// Remembers what it was asked.
@MainActor final class FakeReader: ReaderActions {
    var isSelecting = false
    var revealed: [String] = []
    func scroll(lines: Int) {}
    func scroll(halfPages: Int) {}
    func goToStart() {}
    func goToEnd() {}
    func goToPage(_ number: Int) {}
    func beginFind() {}
    func goToMatch(_ offset: Int) {}
    func goToHighlight(_ offset: Int) {}
    func goInHistory(_ offset: Int) {}
    func reveal(highlight id: String) { revealed.append(id) }
}

final class FakeReaderController: NSViewController {
    let reader: FakeReader
    let workspace: Workspace
    init(_ reader: FakeReader, _ workspace: Workspace) {
        self.reader = reader
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    override func loadView() {
        view = NSView()
        workspace.reader = reader
    }
}

extension NSMenu {
    /// Every command in it, whatever menu it stands in.
    var commands: [CommandItem] { items.flatMap { ($0 as? CommandItem).map { [$0] } ?? $0.submenu?.commands ?? [] } }
}
