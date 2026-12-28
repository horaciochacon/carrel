import AppKit
import Foundation
import Kit
import Library
import PDFKit
import Support
import Testing

@testable import Reader

/// One after the other: they need the main thread, and some look at the clock.
@Suite(.serialized) @MainActor struct ReaderControllerTests {}

/// A paper open in the reader, in a window that is never on the screen. Its folder goes with it.
@MainActor final class Desk {
    static let key = "xu2020future"

    private let folder: TemporaryFolder
    var root: URL { folder.url }
    let work: Workspace
    let window: NSWindow
    private(set) var reader: ReaderController
    private var engine: KeyEngine
    /// What the user is asked, and the answer.
    var questions: [LossQuestion] = []
    var answer = true

    /// - Parameter pages: what the pages of the main text say.
    init(
        pages: [String] = Desk.pages(3), pdf: Data? = nil, appendix: [String]? = nil, show: Bool = true,
        size: NSSize = NSSize(width: 744, height: 700)
    ) async throws {
        DeskApp.use()
        let folder = try TemporaryFolder()
        self.folder = folder
        let root = folder.url
        let source = root.appending(path: "source.pdf")
        let store = LibraryStore(root: root)
        _ = await store.load()
        let reference = Reference(
            type: "article", key: Self.key,
            fields: ["author": "Xu, Chi and Kohler, Tim and Lenton, Tim", "title": "Future of the human climate niche", "date": "2020"])
        try (pdf ?? SamplePDF.make(pages: pages.count) { pages[$0] }).write(to: source)
        _ = try await store.add(reference, pdf: source)
        if let appendix {
            try SamplePDF.make(pages: appendix.count) { appendix[$0] }.write(to: source)
            _ = try await store.addPDF(source, label: "Appendix", to: Self.key)
        }
        try? FileManager.default.removeItem(at: source)

        work = Workspace(store: LibraryStore(root: root), features: [ReaderFeature.feature])
        let commands = work.registry.commands
        #expect(work.registry.problems.isEmpty)
        let keys = KeyMap(commands: commands, views: work.registry.views, user: [])
        #expect(keys.problemsWithDefaults.isEmpty)
        engine = KeyEngine(bindings: keys.bindings)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        await work.catalogue.loaded()
        work.open(Self.key)
        let tab = try #require(work.current)
        reader = ReaderController(tab: tab, workspace: work)
        work.confirm = { [weak self] question in
            self?.questions.append(question)
            return self?.answer ?? false
        }
        window.contentView?.addSubview(reader.view)
        reader.view.frame = window.contentView?.bounds ?? .zero
        if show { try await ready() }
    }

    static func pages(_ count: Int) -> [String] {
        (0..<count).map { page in
            "Page \(page + 1) begins here. "
                + (0..<40).map { "Sentence \($0) tells how towns grow along slow rivers. " }.joined()
        }
    }

    /// Waits until the PDF is there with the text of the pages in sight.
    func ready() async throws {
        #expect(await eventually { self.pdf != nil && !self.view.shownPagesOfTest.isEmpty })
        for page in pdf?.shownPages ?? [] { _ = await pdf?.text(page) }
        Watch.catchUp()
    }

    /// With a highlight that has a thought and is the current one, as the catalogue says too.
    static func withAThought(_ thought: String = "Use this for the gap.") async throws -> (desk: Desk, id: String) {
        let desk = try await Desk()
        let id = try await desk.highlight(withThought: thought)
        #expect(await desk.saved { $0.thoughts[id] == thought })
        return (desk, id)
    }

    /// The thought is in the note then, but the catalogue may not have heard of it yet.
    /// - Returns: the id of the highlight, which is the current one.
    func highlight(withThought thought: String) async throws -> String {
        try click("towns")
        press("ve2")
        #expect(await saved { $0.highlights.count == 1 })
        let id = try #require(work.currentHighlight)
        _ = try await work.store.setThought(thought, for: id, in: Self.key, was: nil)
        return id
    }

    /// Another reader for the same tab, as when the first was let go.
    func replaceReader() throws {
        reader.view.removeFromSuperview()
        reader = ReaderController(tab: try #require(work.current), workspace: work)
        reader.view.frame = window.contentView?.bounds ?? .zero
        window.contentView?.addSubview(reader.view)
    }

    var pdf: ReadingPDF? { reader.pdf }
    var pdfs: OpenPDFs { OpenPDFs.of(work) }
    /// Only used once the PDF is there.
    var view: PageView { pdf!.view }
    var paper: Paper { get throws { try #require(work.catalogue.paper(Desk.key)) } }
    var file: URL { root.appending(path: "\(Desk.key)/main.pdf") }
    var page: Int { pdf?.view.position()?.page ?? -1 }

    /// Nothing in the paper's folder can be written any more, or again.
    func lock(_ isLocked: Bool) {
        let folder = root.appending(path: Self.key).path
        try? FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o555 : 0o755], ofItemAtPath: folder)
    }

    /// Only the note keeps as it is.
    func lockNote(_ isLocked: Bool) {
        let folder = root.appending(path: Self.key)
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "md" {
            try? FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: file.path)
        }
    }

    /// Only the file with the highlights keeps as it is.
    func lockHighlights(_ isLocked: Bool) {
        let file = root.appending(path: "\(Self.key)/\(PaperFiles.highlights)").path
        try? FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: file)
    }

    // MARK: Hands

    /// Letters one after the other, as the window sends them.
    func press(_ keys: String) {
        // Test keys are written by hand, so they can be read.
        for key in try! Key.sequence(keys) {
            if case .run(let id, let count) = engine.feed(key, mode: work.mode) { work.run(id, count: count) }
            Watch.catchUp()
        }
    }

    func event(_ type: NSEvent.EventType, _ point: CGPoint, on page: Int, clicks: Int = 1, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        let place = view.convert(view.convert(point, from: pdf!.document.page(at: page)!), to: nil)
        return NSEvent.mouseEvent(
            with: type, location: place, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    /// PDFKit follows the mouse by itself, so what comes after the press is there before it.
    func drag(from: CGPoint, to: CGPoint, on page: Int = 0, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
        if from != to {
            for step in 1...3 {
                let part = CGFloat(step) / 3
                let point = CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
                DeskApp.waiting.append(event(.leftMouseDragged, point, on: page, flags))
            }
        }
        DeskApp.waiting.append(event(.leftMouseUp, to, on: page, clicks: clicks, flags))
        view.mouseDown(with: event(.leftMouseDown, from, on: page, clicks: clicks, flags))
        DeskApp.waiting = []
        Watch.catchUp()
    }

    func click(_ point: CGPoint, on page: Int = 0) { drag(from: point, to: point, on: page) }

    /// The middle of the first place where the page says this.
    func place(of words: String, on page: Int = 0) throws -> CGRect {
        let page = try #require(pdf?.document.page(at: page))
        let range = (try #require(page.string) as NSString).range(of: words)
        try #require(range.location != NSNotFound)
        return try #require(page.selection(for: range)).bounds(for: page)
    }

    func click(_ word: String, on page: Int = 0) throws {
        let box = try place(of: word, on: page)
        // Nobody can click what is not in sight.
        if let sheet = pdf?.document.page(at: page) { view.reveal(box, on: sheet) }
        click(CGPoint(x: box.midX, y: box.midY), on: page)
    }

    // MARK: Waiting

    func eventually(within time: Duration = .seconds(20), _ holds: () -> Bool) async -> Bool {
        await Support.eventually(within: time, every: .milliseconds(5)) {
            window.contentView?.layoutSubtreeIfNeeded()
            return holds()
        }
    }

    /// What is in the file, read by a store of its own.
    func stored() async -> Paper? {
        let store = LibraryStore(root: root)
        _ = await store.load()
        return await store.paper(Desk.key)
    }

    func saved(_ holds: @escaping (Paper) -> Bool) async -> Bool {
        await eventually { self.work.catalogue.paper(Desk.key).map(holds) ?? false }
    }
}

/// Keeps the events of the mouse to itself. Putting them into the real queue, as PDFKit also does,
/// ends the run loop that the tests live in.
final class DeskApp: NSApplication {
    static var waiting: [NSEvent] = []

    /// It adds no storage, so the one app of this process can become it at any time.
    static func use() { if !(shared is DeskApp) { object_setClass(NSApplication.shared, DeskApp.self) } }

    override func postEvent(_ event: NSEvent, atStart: Bool) { Self.waiting.insert(event, at: atStart ? 0 : Self.waiting.count) }

    override func nextEvent(
        matching mask: NSEvent.EventTypeMask, until end: Date?, inMode mode: RunLoop.Mode, dequeue: Bool
    ) -> NSEvent? {
        guard let place = Self.waiting.firstIndex(where: { mask.contains(NSEvent.EventTypeMask(type: $0.type)) }) else { return nil }
        return dequeue ? Self.waiting.remove(at: place) : Self.waiting[place]
    }
}

extension PageView {
    /// Whether the pages have been laid out.
    fileprivate var shownPagesOfTest: [PDFPage] { visiblePages }
}
