import AppKit
import Kit
import Library
import PDFKit

/// `Carrel --measure --library <folder>`: does what a user does and prints how long each thing took.
///
/// Each line is a name, a tab, and the times in milliseconds with a space between them. What the
/// library has nothing for is said at the end, as an error. It all happens on a copy: see `MeasureRun`.
@MainActor final class Measure {
    struct Options {
        let library: URL
        /// The papers to open, in this order; those added last when empty.
        var papers: [String] = []
        /// Those to have open in tabs; `papers` and others up to ten when empty.
        var tabs: [String] = []
        enum Part: String { case first, tabs, highlights }
        /// The launch and one part, such as the first paper; nil for everything.
        var only: Part?
        /// Opens the first paper the moment the launch is over, and not after a look at the list.
        var isAtOnce = false
        /// Seconds of doing nothing, to see what that costs. Nothing else but opening is timed then.
        var rest: Int?
        /// In front of the user, each time ending with the screen's next frame.
        var isVisible = false
        /// Given by the first app to the second: the folder with the copy.
        var inside: URL?
        /// Only starts, so that library.bib is written before anything is timed.
        var isPreparing = false

        /// - Returns: nil when the arguments do not ask for measuring.
        init?(_ arguments: [String]) {
            guard arguments.contains("--measure"), let folder = arguments.value(after: "--library") else { return nil }
            library = URL(filePath: folder, directoryHint: .isDirectory)
            func keys(_ name: String) -> [String] { arguments.value(after: name)?.split(separator: ",").map(String.init) ?? [] }
            papers = keys("--papers")
            tabs = keys("--tabs")
            // A word that means nothing here must not come out as a full run.
            if arguments.contains("--only") {
                guard let part = arguments.value(after: "--only").flatMap(Part.init) else { return nil }
                only = part
            }
            isAtOnce = arguments.contains("--at-once")
            inside = arguments.value(after: "--inside").map { URL(filePath: $0, directoryHint: .isDirectory) }
            isPreparing = arguments.contains("--prepare")
            rest = arguments.value(after: "--rest").flatMap(Int.init)
            isVisible = arguments.contains("--visible")
        }
    }

    typealias Failure = Refusal

    let options: Options
    let watch: Stopwatch
    /// Holds the settings and the copy. The first app deletes it.
    private let settings: String
    private let session: Session
    /// Seconds before the launch that only measuring takes.
    private let checking: TimeInterval
    private var keys: [String] = []
    /// What could not be timed, and why.
    private var missing: [String] = []

    /// - Parameter folder: what `MeasureRun` has made. No other library is ever opened.
    init(_ options: Options, inside folder: URL) throws {
        self.options = options
        watch = Stopwatch(isVisible: options.isVisible)
        let library: URL
        (library, checking) = try MeasureRun.library(inside: folder)
        // The app as it starts, with settings of its own and the usual keys.
        settings = folder.appending(path: "settings").path
        guard let defaults = UserDefaults(suiteName: settings) else { throw Failure("There is no place for settings.") }
        let remembered = Remembered(defaults)
        remembered.library = library
        session = Session(remembered: remembered, settingsFile: nil, features: features, isVisible: options.isVisible)
        session.readEarly()
    }

    /// Begins with `application.run()`, as the app does.
    func start(in application: NSApplication) {
        application.delegate = session
        Task {
            var status: Int32 = 0
            do {
                try await all()
                if !missing.isEmpty { throw Failure(missing.joined(separator: " ")) }
            } catch {
                MeasureRun.say(error)
                status = 1
            }
            UserDefaults.standard.removePersistentDomain(forName: settings)
            exit(status)
        }
    }

    /// The rest goes on, but the run fails, so that nobody takes this for a quick step.
    func miss(_ name: String, _ why: String) { missing.append("“\(name)” was left out: \(why)") }

    func say(_ name: String, _ times: [Double]) {
        print(name + "\t" + times.map { String(format: "%.2f", $0) }.joined(separator: " "))
        fflush(stdout)
    }

    func pause(_ milliseconds: Int) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    // MARK: Steps

    private func all() async throws {
        while session.controller == nil { await Task.yield() }
        watch.window = controller.window
        _ = try await watch.end("launch") { self.showsCatalogue }
        if options.isPreparing {
            // It is written a moment after the papers are there, by the store, which then answers.
            try await pause(600)
            _ = await work.store.paper("")
            return
        }
        guard let start = Usage.start else { throw Failure("The Mac does not say when the app began.") }
        say("launch", [(Date().timeIntervalSince(start) - checking) * 1000])

        keys = options.papers.isEmpty ? Array(work.catalogue.papers.filter { !$0.parts.isEmpty }.prefix(5).map(\.id)) : options.papers
        guard !keys.isEmpty, keys.allSatisfy({ work.catalogue.paper($0)?.parts.isEmpty == false }) else {
            throw Failure("A paper to open is not in the library, or has no PDF.")
        }
        if options.only == .highlights { return try await highlight() }
        if options.only == .tabs { return try await switchTabs() }
        // Someone who has just opened the app mostly looks at it for a moment.
        if !options.isAtOnce { try await pause(500) }
        try await openFirst()
        if options.only == .first { return }
        if let rest = options.rest { return try await doNothing(for: rest) }
        try await openAgain()
        try await switchPDFs()
        try await search("")
        try await scroll()
        if let marked {
            try await show(marked.id)
            try await pause(300)
            try await search(" with many highlights")
        } else {
            miss("search with many highlights", "no paper has highlights.")
        }
        try await switchTabs()
        closeAll()
        try await highlight()
    }

    /// The paper with the most highlights.
    private var marked: Paper? {
        work.catalogue.papers.filter { !$0.highlights.isEmpty && !$0.parts.isEmpty }.max { $0.highlights.count < $1.highlights.count }
    }

    func closeAll() { work.tabs.forEach(work.close) }

    private func openFirst() async throws {
        for (place, key) in keys.enumerated() {
            let name = place > 0 ? "open" : options.isAtOnce ? "open a PDF at once" : "open the first PDF of all"
            say("\(name) \(key)", [try await open(key)])
            guard let ink = pages?.inkOnPages, ink > 0 else { throw Failure("The pages of \(key) were drawn blank.") }
            if options.only == nil { try await pause(700) }
        }
    }

    /// Closed and opened again: read from the disk once more, by an app that has shown it before.
    private func openAgain() async throws {
        for key in keys {
            var times: [Double] = []
            for _ in 0..<5 {
                work.close(paper: key)
                try await pause(150)
                times.append(try await open(key))
                try await pause(150)
            }
            say("open again \(key)", times)
        }
    }

    private func switchPDFs() async throws {
        guard let paper = work.catalogue.papers.first(where: { $0.parts.count > 1 }) else {
            return miss("switch PDF", "no paper has two PDFs.")
        }
        try await show(paper.id)
        try await pause(300)
        func turn() async throws -> Double { try await showOther("PDF") { self.controller.run("next-pdf") } }
        say("open appendix", [try await turn()])
        var times: [Double] = []
        for _ in 0..<20 {
            try await pause(20)
            times.append(try await turn())
        }
        say("switch PDF", times)
    }

    private static let words = ["climate river", "author12", "zebra", "health 1994"]

    /// - Parameter place: where the user was, for the name of the lines.
    private func search(_ place: String) async throws {
        let shell = Shell.of(work)
        var (firsts, others): ([Double], [Double]) = ([], [])
        for word in Self.words {
            controller.run("search-papers")
            for (number, letter) in word.enumerated() {
                let time = try await watch.time("search", { self.press(letter) })
                if number == 0 { firsts.append(time) } else { others.append(time) }
                try await pause(5)
            }
            guard shell.query == word else { throw Failure("The letters did not reach the search.") }
            shell.query = ""
            work.focus = .reader
            controller.catchUp()
            watch.draw()
            try await pause(50)
        }
        say("search, first letter" + place, firsts)
        say("search, a letter" + place, others)

        var opens: [Double] = []
        (firsts, others) = ([], [])
        for word in Self.words {
            opens.append(try await watch.time("palette", { self.controller.run("palette") }) { shell.palette.isOpen })
            _ = try await watch.end("palette field") { self.controller.window.firstResponder is NSTextView }
            for (number, letter) in word.enumerated() {
                let time = try await watch.time("palette", { self.press(letter) }) { shell.palette.isUpToDate }
                if number == 0 { firsts.append(time) } else { others.append(time) }
                try await pause(5)
            }
            guard shell.palette.query == word else { throw Failure("The letters did not reach the palette.") }
            shell.palette.close()
            controller.catchUp()
            try await pause(50)
        }
        say("palette, opening" + place, opens)
        say("palette, first letter" + place, firsts)
        say("palette, a letter" + place, others)
    }

    /// In the longest PDF. A step is what the interface is busy with; the pages come after it by themselves.
    private func scroll() async throws {
        var longest: (key: String, pages: Int)?
        for key in keys {
            try await show(key)
            let count = pages?.document?.pageCount ?? 0
            if count > longest?.pages ?? 0 { longest = (key, count) }
        }
        guard let longest else { throw Failure("No PDF has pages to scroll.") }
        try await show(longest.key)
        work.reader?.goToStart()
        try await pause(300)
        var (steps, drawn): ([Double], [Double]) = ([], [])
        for _ in 0..<150 {
            steps.append(try await watch.time("scroll", { self.press("j") }))
            try await pause(8)
        }
        say("scroll a step", steps)
        steps = []
        for _ in 0..<40 {
            let start = CACurrentMediaTime()
            steps.append(try await watch.time("scroll", { self.controller.run("half-page-down") }))
            let end = try await watch.end("scroll") { self.pages?.hasDrawnPages ?? false }
            drawn.append((end - start) * 1000)
            try await pause(8)
        }
        say("scroll half a page", steps)
        say("scroll half a page, all drawn", drawn)
    }

    /// Writes, into the copy like everything else.
    private func highlight() async throws {
        var hasText = false
        for key in Set(keys + [marked?.id].compactMap(\.self)).sorted() {
            try await show(key)
            try await pause(700)
            guard let pages, let page = pages.document?.page(at: 0) else { throw Failure("\(key) shows no pages.") }
            // A scan has no text to select, and none that could be slow.
            guard page.numberOfCharacters > 0 else {
                FileHandle.standardError.write(Data("\(key) has no text to highlight.\n".utf8))
                continue
            }
            hasText = true
            var (shown, saved): ([Double], [Double]) = ([], [])
            for number in 0..<12 {
                work.reader?.goToPage(number % (pages.document?.pageCount ?? 1) + 1)
                try await pause(250)
                // Another length each time, as the same words again would only change colour.
                ("v" + String(repeating: "j", count: number + 1)).forEach(press)
                guard work.reader?.isSelecting == true else { throw Failure("No text was selected in \(key).") }
                _ = try await watch.end("selection") { pages.hasDrawnPages }
                try await pause(50)
                let count = work.catalogue.paper(key)?.highlights.count ?? 0
                let before = pages.drawnHighlights
                let start = CACurrentMediaTime()
                shown.append(
                    try await watch.time("highlight", { self.press(Character("\(number % 6 + 1)")) }) { pages.drawnHighlights > before })
                let end = try await watch.end("saving") { self.work.catalogue.paper(key)?.highlights.count == count + 1 }
                saved.append((end - start) * 1000)
            }
            say("highlight \(key)", shown)
            say("highlight in the panel \(key)", saved)
        }
        if !hasText { miss("highlight", "none of the papers has text.") }
    }

    private func doNothing(for seconds: Int) async throws {
        try await calmDown()
        say("memory in MB", [Usage.memory])
        let used = Usage.processor
        try await pause(seconds * 1000)
        say("processor at rest in percent", [(Usage.processor - used) / Double(seconds) * 100])
        try await fillTabs()
    }

    /// Until every PDF has been read ahead.
    func calmDown() async throws { try await Self.waitForRest(atMost: .seconds(60), every: .seconds(2)) { Usage.processor } }

    /// An app that never comes to rest is measured all the same after a while, and fails by what it uses.
    /// - Parameter used: seconds of processor time so far.
    static func waitForRest(atMost limit: Duration, every pause: Duration, used: () -> Double) async throws {
        let end = ContinuousClock.now + limit
        var before = -1.0
        while used() - before > 0.05, .now < end {
            before = used()
            try await Task.sleep(for: pause)
        }
    }

    // MARK: The window

    /// There is one from the moment the library opens, and nothing here is asked before that.
    var controller: WindowController {
        guard let controller = session.controller else { preconditionFailure("measuring without a window") }
        return controller
    }
    var work: Workspace { controller.workspace }

    var pages: PDFView? { watch.window?.contentView?.all(PDFView.self).first }

    /// Every row in sight is there with its words.
    private var showsCatalogue: Bool {
        guard work.catalogue.isRead, let table = watch.window?.contentView?.all(CatalogueTable.self).first else { return false }
        let rows = table.rows(in: table.visibleRect)
        guard rows.length > 1 else { return false }
        return (rows.location..<rows.location + rows.length).allSatisfy { row in
            guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) else { return false }
            // A heading leaves the drawing to the label in it.
            return !(cell is PaperCell) || cell.layer?.contents != nil
        }
    }

    func open(_ key: String) async throws -> Double {
        guard work.shown?.paper != key else { throw Failure("\(key) was on show already, so opening it cannot be timed.") }
        return try await showOther(key) { work.open(key) }
    }

    /// The same without the time, which may be none.
    func show(_ key: String) async throws { if work.shown?.paper != key { _ = try await open(key) } }

    /// From what the user does until other pages are there, with everything in sight on them.
    func showOther(_ name: String, _ action: () -> Void) async throws -> Double {
        let before = pages
        return try await watch.time(
            name,
            {
                action()
                controller.catchUp()
            }
        ) { [weak before] in self.pages.map { $0 !== before && $0.hasDrawnPages } ?? false }
    }

    func press(_ letter: Character) {
        guard let window = watch.window,
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: String(letter), charactersIgnoringModifiers: String(letter),
                isARepeat: false, keyCode: 0)
        else { return }
        window.sendEvent(event)
    }
}

extension [String] {
    /// What stands after a flag among the arguments, as in `--library <folder>`.
    func value(after flag: String) -> String? {
        guard let place = firstIndex(of: flag), indices.contains(place + 1) else { return nil }
        return self[place + 1]
    }
}
