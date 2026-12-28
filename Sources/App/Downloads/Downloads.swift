import Foundation
import Kit
import Library
import Sources

/// Takes the PDFs that the user downloads for a paper, and leaves the files in Downloads as they are.
@MainActor final class Downloads {
    /// nil where nobody may look, as in tests.
    var folder: URL?
    var pause = Duration.seconds(1)
    /// So long after the browser was opened, a PDF is still thought to be for the paper.
    var patience = Duration.seconds(20 * 60)
    /// By DOI, as a key may change meanwhile.
    private var waits: [String: Task<Void, Never>] = [:]

    private struct Mark: Hashable {
        let name: String
        let size: Int
        let changed: Date?
    }

    func stop() {
        folder = nil
        end()
    }

    /// Takes nothing more for what was opened until now.
    func end() {
        waits.values.forEach { $0.cancel() }
        waits = [:]
    }

    /// - Parameter open: opens the browser, once it is known what is in Downloads already. The Mac may ask
    ///   the user first whether the app may look there.
    func wait(for doi: String, in workspace: Workspace, open: @escaping () -> Void) {
        guard let folder else { return open() }
        let id = LibraryStore.bareDOI(doi)
        waits[id]?.cancel()
        waits[id] = Task { [weak self, weak workspace, pause, patience] in
            let there = await Self.look(in: folder)
            guard !Task.isCancelled else { return }
            open()
            guard var known = there else {
                workspace?.notice =
                    "Carrel may not look in Downloads, so drop the PDF here when you have it. You can allow it in System Settings, Privacy & Security, Files and Folders."
                return
            }
            var word = Word(doi: id)
            var last: Set<Mark> = []
            let end = ContinuousClock.now + patience
            while ContinuousClock.now < end {
                guard let workspace, word.say(in: workspace) else { break }
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled else { return }
                let now = await Self.look(in: folder) ?? known
                guard !Task.isCancelled else { return }
                // Twice the same, so nothing is being added to it any more.
                for mark in now.subtracting(known).intersection(last).sorted(by: { $0.name < $1.name }) {
                    let isDone = await Self.take(folder.appending(path: mark.name), doi: id, telling: &word, in: workspace)
                    guard !Task.isCancelled else { return }
                    if isDone { known.insert(mark) }
                }
                last = now
            }
            guard !Task.isCancelled, let self else { return }
            waits[id] = nil
            if let workspace { word.end(in: workspace) }
        }
    }

    /// What the user is told about one paper meanwhile. A download from the open archives has its own to
    /// say, so this may have to wait, and is said again if that one took it away.
    private struct Word {
        let doi: String
        private var note: PaperFetch.Note? = PaperFetch.Note(text: "Waiting for the PDF in Downloads…", isWorking: true)
        private var isSaid = false
        private var key: String?
        /// What the paper had. More of it may settle what was said.
        private var had: (count: Int, isPublished: Bool)?

        init(doi: String) { self.doi = doi }

        mutating func ask(_ text: String, about file: URL) {
            (note, isSaid) = (PaperFetch.Note(text: text, next: .use(file)), false)
        }

        /// - Returns: false when the paper is gone, or has another DOI.
        @MainActor mutating func say(in workspace: Workspace) -> Bool {
            guard let now = workspace.catalogue.key(doi: doi), let paper = workspace.catalogue.paper(now) else { return false }
            key = now
            let fetch = Shell.of(workspace).fetch, isPublished = paper.hasPublishedText
            if let had {
                // One that an open archive gave is no answer to a question.
                let isMore = paper.parts.count > had.count && !fetch.isBusy(with: now)
                if isPublished && !had.isPublished || isMore && (isPublished || note?.isWorking == false) { clear(in: workspace) }
            }
            had = (paper.parts.count, isPublished)
            if let note, !isSaid || fetch.notes[now] == nil { isSaid = fetch.tell(note, about: now) || isSaid }
            return true
        }

        /// A question stays until the user has answered it.
        @MainActor mutating func end(in workspace: Workspace) { if note?.isWorking == true { clear(in: workspace) } }

        @MainActor private mutating func clear(in workspace: Workspace) {
            let fetch = Shell.of(workspace).fetch
            if let key, let note, fetch.notes[key] == note { fetch.tell(nil, about: key) }
            note = nil
        }
    }

    /// - Returns: nil when the folder cannot be read.
    @concurrent private nonisolated static func look(in folder: URL) async -> Set<Mark>? {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        else { return nil }
        return Set(
            files.filter { $0.pathExtension.lowercased() == "pdf" }.compactMap { file in
                guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true, let size = values.fileSize,
                    size > 0
                else { return nil }
                return Mark(name: file.lastPathComponent, size: size, changed: values.contentModificationDate)
            })
    }

    /// - Returns: whether the file need not be looked at again.
    private static func take(_ file: URL, doi: String, telling word: inout Word, in workspace: Workspace) async -> Bool {
        let catalogue = workspace.catalogue
        guard let key = catalogue.key(doi: doi) else { return true }
        let match = await PDFMatch.of(file, doi: doi, title: catalogue.summary(key)?.title ?? "")
        guard !Task.isCancelled, let key = catalogue.key(doi: doi), let paper = catalogue.paper(key) else { return true }
        let label: String
        switch match {
        case .unfinished: return false
        case .unsure:
            word.ask("“\(file.lastPathComponent)” came, and may not be this paper.", about: file)
            return true
        case .paper where paper.hasPublishedText:
            word.ask("“\(file.lastPathComponent)” came, but this paper has its PDF already.", about: file)
            return true
        case .paper: label = OpenPapers.File.Kind.paper.label
        case .supplement: label = paper.freeLabel("Appendix")
        }
        do {
            _ = try await Shell.of(workspace).fetch.whole {
                try await PaperSaving(workspace: workspace).addPDF(file, label: label, to: key)
            }
        } catch {
            word.ask("“\(file.lastPathComponent)” came, but was not added. \(error.localizedDescription)", about: file)
        }
        return true
    }
}
