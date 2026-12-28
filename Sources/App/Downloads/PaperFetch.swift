import Foundation
import Kit
import Library
import Observation
import Sources

/// Brings a paper its open PDF and its appendices, while the user goes on with something else.
@MainActor @Observable final class PaperFetch {
    /// What the user may do about a file that did not come.
    enum Next: Equatable {
        case browse(URL), rest, again, library
        /// A file in Downloads, if the user says that it is the one.
        case use(URL)

        var title: String {
            switch self {
            case .browse: "Open in Browser"
            case .rest: "Get Them"
            case .again: "Try Again"
            case .library: "Open Through My Library"
            case .use: "Use It"
            }
        }

        @MainActor func run(_ key: String, in workspace: Workspace) {
            let shell = Shell.of(workspace)
            switch self {
            case .browse(let page): shell.browse(page)
            case .rest, .again: shell.fetch.begin(key, everything: true, in: workspace)
            case .library: LibraryAccess.open(key, in: workspace)
            case .use(let file): shell.show(AddPaper(in: workspace, pdf: file, to: key), in: workspace)
            }
        }
    }

    struct Note: Equatable {
        var text: String
        var isWorking = false
        var next: Next?
    }

    /// One paper's, under way.
    fileprivate final class Run {
        let everything: Bool
        /// Nobody asked for it, so nobody needs to hear that there was nothing.
        let isQuiet: Bool
        var doi: String?
        var task: Task<Void, Never>?
        init(everything: Bool, isQuiet: Bool) {
            self.everything = everything
            self.isQuiet = isQuiet
        }
    }

    /// nil where nobody may be asked, as in tests.
    var source: OpenPapers?
    /// Gives nil where no program can read Word files.
    @ObservationIgnored var converter: () -> WordConverter? = { nil }
    /// By the paper's key. A paper that got everything has none.
    private(set) var notes: [String: Note] = [:]
    @ObservationIgnored private var runs: [String: Run] = [:]
    /// The papers that were looked for since the app was opened, with their DOI.
    @ObservationIgnored private var tried: Set<[String]> = []
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// How long a paper is on show before it is looked for, so that going past it asks nobody.
    @ObservationIgnored var patience = Duration.seconds(1)
    /// How many files are on their way into the library right now.
    @ObservationIgnored private var adding = 0

    /// So many places are tried for the paper itself.
    private static let tries = 6

    /// Looks once for what the paper on show may lack, such as one from before appendices came by themselves.
    func check(in workspace: Workspace) {
        waiting?.cancel()
        waiting = nil
        guard let key = lacking(in: workspace) else { return }
        waiting = Task { [weak self, weak workspace, patience] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let self, let workspace, lacking(in: workspace) == key else { return }
            begin(key, isQuiet: true, in: workspace)
        }
    }

    /// The paper on show, if the archives have not told all about it.
    private func lacking(in workspace: Workspace) -> String? {
        guard source != nil, workspace.configuration[AppSettings.automatic],
            let paper = workspace.shownPaper, let doi = paper.reference.doi,
            paper.searched != doi, runs[paper.id] == nil, !tried.contains([paper.id, doi])
        else { return nil }
        return paper.id
    }

    /// - Parameters:
    ///   - everything: also the largest files, since the user asks for them.
    ///   - isNew: the paper was added just now, so what goes on under its key is about another.
    ///   - isQuiet: nobody asked for it.
    func begin(_ key: String, everything: Bool = false, isNew: Bool = false, isQuiet: Bool = false, in workspace: Workspace) {
        guard let source else { return }
        if let old = runs[key] {
            if !isNew, !old.isQuiet || isQuiet, old.doi == nil || old.doi == workspace.catalogue.paper(key)?.reference.doi { return }
            old.task?.cancel()
        }
        // What was said before may not be so any more.
        (runs[key], notes[key]) = (nil, nil)
        guard everything || workspace.configuration[AppSettings.automatic] else { return }
        let run = Run(everything: everything, isQuiet: isQuiet)
        runs[key] = run
        run.task = Task { [weak self, weak workspace] in
            guard let self, let workspace else { return }
            let note = await bring(key, for: run, from: source, in: workspace)
            // Another may have taken its place.
            guard runs[key] === run else { return }
            runs[key] = nil
            notes[key] = note
        }
    }

    /// What is under way or was said about a paper, for `follow`.
    struct State {
        fileprivate let run: Run?
        fileprivate let note: Note?
    }

    /// Before the paper is renamed, since a download may end while that is done, and then has nowhere to go.
    func state(of key: String) -> State { State(run: runs[key], note: notes[key]) }

    /// Goes on under the paper's new key.
    func follow(_ key: String, to new: String, from state: State, in workspace: Workspace) {
        notes[key] = nil
        runs.removeValue(forKey: key)?.task?.cancel()
        if let run = state.run {
            begin(new, everything: run.everything, isNew: true, isQuiet: run.isQuiet, in: workspace)
        } else {
            notes[new] = state.note
        }
    }

    func isBusy(with key: String) -> Bool { runs[key] != nil }

    /// From elsewhere, unless something is being fetched, which has more to say.
    /// - Returns: whether it was said.
    @discardableResult func tell(_ note: Note?, about key: String) -> Bool {
        guard runs[key] == nil else { return false }
        notes[key] = note
        return true
    }

    /// For a file that goes into the library, which `end` waits for.
    func whole<Result>(_ add: () async throws -> Result) async rethrows -> Result {
        adding += 1
        defer { adding -= 1 }
        return try await add()
    }

    /// Nothing comes into a library that the user has left.
    func stop() {
        source = nil
        runs.values.forEach { $0.task?.cancel() }
    }

    /// Stops, once a file that is being added is there.
    func end() async {
        runs.values.forEach { $0.task?.cancel() }
        while adding > 0 { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// What the steps of one run are about.
    @MainActor private struct Job {
        let key: String, doi: String, title: String
        let run: Run
        let source: OpenPapers, found: OpenPapers.Found
        let workspace: Workspace
        /// Nobody asked, and the paper has a PDF.
        let isQuiet: Bool

        var paper: Paper? { workspace.catalogue.paper(key) }
        /// Whether the paper is still the one that this is about. Its key may have gone to another.
        var isCurrent: Bool { !Task.isCancelled && paper?.reference.doi == doi }
    }

    /// How it went, for the note at the end.
    private struct Report {
        var problems: [String] = []
        var next: Next?
        var added = 0
        /// Something did not answer or broke off, so there may be more another time.
        var wasCutOff = false
        /// A PDF came and could not be put into the library, so no other is tried.
        var isUnsaved = false

        // Appendices that are not there: too large to come by themselves, not come, and Word files of
        // which no PDF could be made, with and without a program for it.
        var large: [Int] = [], failed = 0, unconverted: [String] = [], unreadable: [String] = []

        /// Only the first thing to do is offered.
        mutating func add(_ problem: String, _ next: Next? = nil) {
            problems.append(problem)
            self.next = self.next ?? next
        }
    }

    /// - Returns: what the user should know in the end.
    private func bring(_ key: String, for run: Run, from source: OpenPapers, in workspace: Workspace) async -> Note? {
        let catalogue = workspace.catalogue
        guard await workspace.arrives({ catalogue.paper(key) != nil }), let paper = catalogue.paper(key) else {
            return Task.isCancelled ? nil : Note(text: "The library has not caught up, so no PDF was looked for.", next: .again)
        }
        guard let doi = paper.reference.doi else { return nil }
        run.doi = doi
        tried.insert([key, doi])
        // A paper without any PDF says that one is being looked for.
        let isQuiet = run.isQuiet && !paper.parts.isEmpty
        if !isQuiet { say(paper.hasPublishedText ? "Looking for an appendix…" : "Looking for an open PDF…", about: key, in: run) }
        // Not the key that stands in for a missing title, as files are checked against this.
        let title = catalogue.summary(key)?.title ?? ""
        let found: OpenPapers.Found
        do { found = try await source.find(doi: doi) } catch {
            return error == .cancelled || isQuiet ? nil : Note(text: "The open archives could not be reached.", next: .again)
        }
        let job = Job(key: key, doi: doi, title: title, run: run, source: source, found: found, workspace: workspace, isQuiet: isQuiet)
        var report = Report(wasCutOff: found.isArchiveSilent || found.isIndexSilent)
        if !paper.hasPublishedText {
            guard await bringText(of: paper, for: job, into: &report) else { return nil }
        }
        guard await bringAppendices(for: job, into: &report) else { return nil }
        let isAnswered = !found.isArchiveSilent && (!report.wasCutOff || job.paper?.hasPublishedText == true)
        if isAnswered, report.failed == 0, !report.isUnsaved { try? await workspace.store.setSearched(doi, of: key) }
        return note(on: job, report)
    }

    private func say(_ text: String, about key: String, in run: Run) {
        if runs[key] === run { notes[key] = Note(text: text, isWorking: true) }
    }

    /// Brings the paper itself.
    /// - Parameter paper: as it was before anything came.
    /// - Returns: false when nobody wants to know any more.
    private func bringText(of paper: Paper, for job: Job, into report: inout Report) async -> Bool {
        let page = job.found.page.map(Next.browse)
        let byLibrary: Next? = job.workspace.configuration[LibraryAccess.proxy].isEmpty ? nil : .library
        // With a draft there already, only the published paper is worth having.
        let files = job.found.papers.filter { !paper.hasMainText || $0.kind == .paper }
        var came: OpenPapers.File.Kind?
        for file in files.prefix(Self.tries) where came == nil && !report.isUnsaved {
            guard job.isCurrent else { return false }
            say("Downloading the PDF…", about: job.key, in: job.run)
            let here: URL
            do {
                guard let file = try await job.source.bring(file, title: job.title) else { continue }
                here = file
            } catch {
                report.wasCutOff = true
                continue
            }
            defer { try? FileManager.default.removeItem(at: here) }
            guard job.isCurrent else { return false }
            // The user may have added one in the meantime, which is the one they want.
            if job.paper?.hasPublishedText == true {
                came = .paper
            } else if await add(here, label: file.kind.label, to: job.key, in: job.workspace) {
                came = file.kind
                report.added += 1
            } else {
                report.isUnsaved = true
            }
        }
        guard job.isCurrent else { return false }
        switch came {
        case .preprint: report.add("This is the preprint, not the published paper.")
        case .manuscript: report.add("This is the author's accepted version, not the published PDF.")
        case .copy: report.add("This copy may not be the published version.")
        case nil where report.isUnsaved: break
        case nil where job.isQuiet && (report.wasCutOff || files.isEmpty): break
        case nil where report.wasCutOff: report.add("The connection failed, or an archive was too busy, before a PDF came.", .again)
        case nil where paper.hasMainText && files.isEmpty: report.add("The published PDF is not openly available.", byLibrary)
        case nil where paper.hasMainText: report.add("No site gave the published PDF.", page ?? byLibrary)
        case nil where page == nil: report.add("No openly available PDF was found.", byLibrary)
        case nil: report.add("It can be read online, but no site gave the PDF. Save it from the browser, then drop it here.", page)
        default: break
        }
        return true
    }

    /// Brings the appendices that the paper does not have.
    /// - Returns: false when nobody wants to know any more.
    private func bringAppendices(for job: Job, into report: inout Report) async -> Bool {
        var had = sizes(of: job.key, in: job.workspace)
        let converter = converter()
        let missing = job.found.appendices.filter { file in
            // Each file there stands for one, as two may be of a size.
            guard let place = file.size.flatMap(had.firstIndex(of:)) else { return true }
            had.remove(at: place)
            return false
        }
        // They are of no use without a PDF of them.
        if converter == nil { report.unreadable = missing.filter(\.isWord).map(\.url.lastPathComponent) }
        let wanted = missing.filter { converter != nil || !$0.isWord }
        // The appendices of one large study can have a gigabyte.
        var room = job.run.everything ? Int.max : job.workspace.configuration[AppSettings.appendices] * 1_000_000
        for (place, file) in wanted.enumerated() where !report.isUnsaved {
            guard job.isCurrent else { return false }
            let size = file.size ?? 0
            guard size <= room, room > 0 else { report.large.append(size); continue }
            say(
                "Downloading appendix \(place + 1) of \(wanted.count)\(file.size.map { ", " + Self.amount($0) } ?? "")…", about: job.key,
                in: job.run)
            guard let here = try? await job.source.bring(file, title: job.title) else { report.failed += 1; continue }
            defer { try? FileManager.default.removeItem(at: here) }
            guard job.isCurrent else { return false }
            var converted: WordConverter.Converted?
            defer { if let converted { try? FileManager.default.removeItem(at: converted.folder) } }
            if file.isWord {
                say("Making a PDF of \(file.name ?? file.url.lastPathComponent)…", about: job.key, in: job.run)
                converted = await converter?.convert(here, type: file.url.pathExtension)
                guard job.isCurrent else { return false }
                guard converted != nil else { report.unconverted.append(file.url.lastPathComponent); continue }
            }
            // One alone is the appendix. Several are easier to tell apart by what the paper calls them.
            let name = job.found.appendices.count > 1 ? file.name : nil
            let label = job.paper?.freeLabel(name ?? "Appendix") ?? "Appendix"
            if await add(converted?.pdf ?? here, label: label, original: converted?.original, to: job.key, in: job.workspace) {
                room -= size
                report.added += 1
            } else {
                report.isUnsaved = true
            }
        }
        return job.isCurrent
    }

    /// - Returns: nil when there is nothing to say.
    private func note(on job: Job, _ report: Report) -> Note? {
        var report = report
        let found = job.found, page = found.page.map(Next.browse)
        if report.isUnsaved {
            // This goes before whatever else could be done.
            report.next = nil
            report.add("A PDF came, but could not be saved in the paper's folder.", .again)
        }
        if !report.large.isEmpty {
            report.add(
                "\(Self.count(report.large.count, "appendix", "appendices")) left, \(Self.amount(report.large.reduce(0, +))).", .rest)
        }
        if report.failed > 0 { report.add("\(Self.count(report.failed, "appendix", "appendices")) did not come.", .again) }
        if !report.unconverted.isEmpty { report.add("No PDF could be made of \(report.unconverted.inWords).", page) }
        if !report.unreadable.isEmpty { report.add("LibreOffice is needed to show \(report.unreadable.inWords).", page) }
        if !found.others.isEmpty {
            report.add("Not PDFs, so only online: \(found.others.inWords).", page)
        } else if !job.isQuiet, found.appendices.isEmpty, job.paper?.parts.count == 1 {
            if found.isArchived {
                report.add(
                    found.reviews > 0
                        ? "The open archive has files about its review, but no appendix." : "The open archive has no appendix for it.")
            } else if !found.isArchiveSilent {
                report.add("No open appendix was found.")
            }
        }
        if found.isArchiveSilent, !job.isQuiet { report.add("The archive with the appendices gave no answer.", .again) }
        if report.problems.isEmpty, job.run.everything, report.added == 0 { report.add("Nothing new was found.") }
        return report.problems.isEmpty ? nil : Note(text: report.problems.joined(separator: " "), next: report.next)
    }

    /// - Returns: whether it is in the library.
    private func add(_ file: URL, label: String, original: URL? = nil, to key: String, in workspace: Workspace) async -> Bool {
        let part = try? await whole { try await PaperSaving(workspace: workspace).addPDF(file, label: label, original: original, to: key) }
        guard let part else { return false }
        // The next one needs a name beside this one.
        _ = await workspace.arrives { workspace.catalogue.paper(key)?.part(part.id) != nil }
        return true
    }

    private func sizes(of key: String, in workspace: Workspace) -> [Int] {
        // Of a Word file, the archive tells the size of that one and not of its PDF. The user may have
        // changed or deleted it since, and what counts is whether its PDF is there.
        (workspace.catalogue.paper(key)?.parts ?? []).compactMap { part in
            let size = try? workspace.store.url(of: part, in: key).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return size == nil ? nil : part.originalSize ?? size
        }
    }

    private static func amount(_ bytes: Int) -> String {
        bytes.formatted(.byteCount(style: .file).locale(.init(identifier: "en")))
    }
    private static func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number) \(number == 1 ? one : many)" }
}
