import Foundation
import Synchronization

/// The library folder: the only thing that writes the user's files.
///
/// They edit the same files elsewhere, so every change reads the file again, is made to what it
/// says now, and goes in only if the file is still the one that was read. Methods do not
/// suspend, so no two changes mix.
public actor LibraryStore {
    /// The keys of papers changed by the app or from outside, for one reader. An empty set says
    /// that only `problems` changed.
    public nonisolated let changes: AsyncStream<Set<String>>
    nonisolated let told: AsyncStream<Set<String>>.Continuation
    nonisolated let root: URL
    let trash: @Sendable (URL) throws -> Void

    var records: [String: PaperRecord] = [:]
    var isLoaded = false
    private var wasOutOfReach = false
    /// Runs while the folder has never been within reach.
    private var retryTask: Task<Void, Never>?
    private var watcher: FolderWatcher?
    var bibliographyTask: Task<Void, Never>?
    var folderProblem: String? { didSet { if folderProblem != oldValue { tellOfProblem() } } }
    var bibliographyProblem: String? { didSet { if bibliographyProblem != oldValue { tellOfProblem() } } }
    private var strayProblems: [String] = []

    /// What is wrong with the library as a whole; a paper's own problems are on the paper.
    public var problems: [String] { [folderProblem, bibliographyProblem].compactMap(\.self) + strayProblems }

    /// - Parameter root: an existing folder. The store never makes one, since a folder that is
    ///   missing is more likely to have been moved.
    public init(root: URL, trash: @escaping @Sendable (URL) throws -> Void = LibraryStore.systemTrash) {
        self.root = root
        self.trash = trash
        (changes, told) = AsyncStream.makeStream()
    }

    deinit {
        cleaning?.cancel()
        told.finish()
    }

    public static let systemTrash: @Sendable (URL) throws -> Void = { file in
        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
    }

    // MARK: Reading

    /// Reads every paper, newest first. `problems` says if the folder cannot be reached.
    public func load() async -> [Paper] {
        readEverything()
        return records.values.map(\.paper).sorted(by: Paper.isNewer)
    }

    /// The same for the catalogue, which puts them in order itself.
    func read() -> (papers: [Paper], isRead: Bool) {
        readEverything()
        return known()
    }

    public func paper(_ key: String) -> Paper? { records[key]?.paper }

    /// Everything in memory, and whether that is the library: until the folder has been read
    /// once, no papers does not mean that there are none.
    func known() -> (papers: [Paper], isRead: Bool) { (records.values.map(\.paper), isLoaded) }

    public nonisolated func url(of part: PDFPart, in key: String) -> URL { file(part.file, of: key) }

    /// The files that a user may want to open elsewhere.
    public enum OwnFile: Sendable { case entry, note }

    /// - Returns: nil when the paper or the file is not there.
    public func url(of file: OwnFile, in key: String) -> URL? {
        guard let record = records[key] else { return nil }
        let url = self.file(file == .entry ? PaperFiles.entry : record.noteFile, of: key)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public nonisolated func folder(of key: String) -> URL { root.appending(path: key, directoryHint: .isDirectory) }

    nonisolated func file(_ name: String, of key: String) -> URL {
        root.appending(path: key).appending(path: name)
    }

    // MARK: Going to another library

    var isClosed = false

    /// Another library is on show from now on. What is on its way is written first, and after that
    /// nothing is, whoever may still ask for it.
    public func close() {
        guard !isClosed else { return }
        if bibliographyTask != nil { updateBibliography() }
        isClosed = true
        watcher = nil
        for task in [retryTask, bibliographyTask, cleaning] { task?.cancel() }
        (retryTask, bibliographyTask) = (nil, nil)
        told.finish()
    }

    private func readEverything() {
        guard !isClosed else { return }
        // Watching starts first, so that no edit falls between the two.
        if watcher == nil {
            watcher = FolderWatcher(folder: root) { [weak self] event in
                Task { await self?.receive(event) }
            }
        }
        guard let names = try? folderNames() else { return retrySoon() }
        refresh(names.union(records.keys), tell: isLoaded)
        guard folderProblem == nil else { return retrySoon() }
        lookForStrays()
        // Whoever called `load` in vain was told of no papers, and has to hear of them, or that
        // there are none.
        if !isLoaded, wasOutOfReach { told.yield(Set(records.keys)) }
        if !isLoaded { cleanUpLater() }
        isLoaded = true
        updateBibliographySoon()
    }

    private var cleaning: Task<Void, Never>?

    /// Long after the launch, which it must not hold up.
    private func cleanUpLater() {
        cleaning = Task.detached(priority: .background) { [weak self, root, trash] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let known = await self?.fileCounts else { return }
            Self.cleanUp(root, known: known, trash: trash)
        }
    }

    /// How many files of each paper the store has seen.
    var fileCounts: [String: Int] { records.mapValues(\.stamps.count) }

    /// To the Trash and not away for good, as one may hold the last words that a user typed.
    static func cleanUp(_ root: URL, known: [String: Int], trash: (URL) throws -> Void, now: Date = Date()) {
        for file in LeftFiles.find(in: root, known: known, now: now) { try? trash(file) }
    }

    /// A folder that is not there cannot be watched, so until it has been read once the store
    /// looks for it. After that the watcher tells when it goes and comes.
    private func retrySoon() {
        guard !isLoaded else { return }
        wasOutOfReach = true
        guard retryTask == nil else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            await self?.retry()
        }
    }

    private func retry() {
        retryTask = nil
        if !isLoaded { readEverything() }
    }

    func ensureLoaded() throws {
        if isClosed { throw LibraryError.closed }
        if !isLoaded { readEverything() }
        _ = try folderNames()
    }

    private func receive(_ event: FolderWatcher.Event) {
        switch event {
        case .everything: readEverything()
        case .names(let names):
            refresh(names)
            if names.contains(Self.bibliography) { updateBibliographySoon() }
            if !names.allSatisfy(CitationKey.canNameFolder) { lookForStrays() }
        }
    }

    /// Papers that do not show because of their folder's name, such as the `key 2` of a sync tool.
    private func lookForStrays() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        let strays = names.filter {
            !$0.hasPrefix(".") && !CitationKey.canNameFolder($0) && PaperRecord.isPaper(root.appending(path: $0))
        }
        let problems = strays.sorted().map {
            "The folder “\($0)” holds a paper, but its name cannot be a citation key, so it is not shown. "
                + "Rename the folder without spaces or signs, or move it away if it is a copy."
        }
        guard problems != strayProblems else { return }
        strayProblems = problems
        tellOfProblem()
    }

    private func tellOfProblem() { if isLoaded { told.yield([]) } }

    /// Everything in the library folder that could be a paper by its name.
    func folderNames() throws -> Set<String> {
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            folderProblem = nil
            return Set(names.filter(CitationKey.canNameFolder))
        } catch {
            let problem = LibraryError.reaching(root, error)
            folderProblem = problem.errorDescription
            throw problem
        }
    }

    /// Brings memory in step with the disk, and tells of the papers whose files are not as the
    /// store last knew them. The store's own writes come by here first, so that the watcher's
    /// word of them finds nothing new.
    func refresh(_ keys: Set<String>, tell: Bool = true) {
        // Out of reach is not the same as empty.
        guard let names = try? folderNames() else { return }
        let keys = Array(keys)
        var changed: Set<String> = []
        var isBibliographyOld = false
        for (key, new) in zip(keys, Self.read(keys.map { names.contains($0) ? $0 : nil }, in: root, previous: records)) {
            let old = records[key]
            guard new?.stamps != old?.stamps || new?.paper.note != old?.paper.note else { continue }
            records[key] = new
            if new?.paper.note == .away { lookAgain(at: key) }
            changed.insert(key)
            if new?.stamps[PaperFiles.entry] != old?.stamps[PaperFiles.entry] { isBibliographyOld = true }
        }
        if tell, !changed.isEmpty { told.yield(changed) }
        if isBibliographyOld { updateBibliographySoon() }
    }

    /// No word comes from the disk when a file goes on being gone.
    private func lookAgain(at key: String) {
        Task { [weak self] in
            try? await Task.sleep(for: PaperRecord.patience + .milliseconds(50))
            await self?.refresh([key])
        }
    }

    private static func read(_ keys: [String?], in root: URL, previous: [String: PaperRecord]) -> [PaperRecord?] {
        let records = Mutex([PaperRecord?](repeating: nil, count: keys.count))
        DispatchQueue.concurrentPerform(iterations: keys.count) { place in
            guard let key = keys[place] else { return }
            let record = autoreleasepool { PaperRecord(key, in: root, previous: previous[key]) }
            records.withLock { $0[place] = record }
        }
        return records.withLock { $0 }
    }

    /// The paper as it is on disk now. Memory stays as it was, to compare with.
    func current(_ key: String, renamedTo new: String? = nil) throws -> PaperRecord {
        // Every change comes by here before it writes.
        if isClosed { throw LibraryError.closed }
        guard try folderNames().contains(key) else { throw LibraryError.unknownPaper(key) }
        let known = records[key]
        var record = PaperRecord(key, in: root, previous: known, renamedTo: new)
        // A sync tool or editor may take a file away just before it puts the new one there.
        for _ in 0..<3 {
            guard let known, record?.lacksAFile(of: known) ?? true else { break }
            Thread.sleep(forTimeInterval: 0.1)
            record = PaperRecord(key, in: root, previous: known, renamedTo: new)
        }
        guard let record else { throw LibraryError.unknownPaper(key) }
        return record
    }
}
