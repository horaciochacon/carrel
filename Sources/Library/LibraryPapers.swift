import Foundation

/// Papers that come, go and get another key.
extension LibraryStore {
    /// The one time that `entry.bib` is written whole. The folder is made under a temporary
    /// name, so a paper is there completely or not at all.
    /// - Parameter source: where the paper came from, as `Paper.source` has it.
    public func add(_ r: Reference, pdf: URL?, source: String? = nil) throws -> Paper {
        try ensureLoaded()
        let names = try folderNames()
        refresh(names.symmetricDifference(records.keys))
        if let doi = r.doi.map(Self.bareDOI),
            let key = records.filter({ $0.value.paper.reference.doi.map(Self.bareDOI) == doi }).keys.min()
        {
            throw LibraryError.alreadyHere(key)
        }
        guard CitationKey.isValid(r.key) else { throw LibraryError.invalidKey(r.key) }
        guard try !isTaken(r.key) else { throw LibraryError.keyTaken(r.key) }
        let entry = Data(BibTeX.format(r).utf8)
        do {
            guard try EntryFile(entry).references.map(\.key) == [r.key] else { throw LibraryError.invalidKey(r.key) }
        } catch let unusable as PaperFiles.Unusable {
            throw LibraryError.unreadable(file: PaperFiles.entry, why: unusable.why)
        }

        let folder = SafeFile.temporary(in: root)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        var parts: [PDFPart] = []
        if let pdf {
            let main = PDFPart(id: PDFPart.mainID, file: "main.pdf", label: "Main text")
            try SafeFile.move(SafeFile.copy(pdf, into: folder), to: folder.appending(path: main.file))
            parts = [main]
        }
        try entry.write(to: folder.appending(path: PaperFiles.entry))
        try PaperFiles.encode(PaperFiles.Manifest(added: Date(), pdfs: parts, source: source))
            .write(to: folder.appending(path: PaperFiles.manifest))
        try PaperFiles.encode([]).write(to: folder.appending(path: PaperFiles.highlights))
        try Data(NoteFile.new(for: r, groups: []).text.utf8).write(to: folder.appending(path: r.key + ".md"))
        try SafeFile.move(folder, to: root.appending(path: r.key))

        refresh([r.key])
        updateBibliography()
        guard let paper = records[r.key]?.paper else { throw LibraryError.unknownPaper(r.key) }
        return paper
    }

    /// The paper's folder goes to the Trash, and nothing else that has a name in the library.
    public func remove(_ key: String) throws {
        try ensureLoaded()
        _ = try current(key)
        try trash(root.appending(path: key))
        records[key] = nil
        told.yield([key])
        updateBibliography()
    }

    package static func bareDOI(_ doi: String) -> String {
        // By hand, as every paper goes through here and a pattern takes a hundred times as long.
        let doi = doi.lowercased()
        for scheme in ["https://", "http://"] where doi.hasPrefix(scheme) {
            let rest = doi.dropFirst(scheme.count)
            for host in ["doi.org/", "dx.doi.org/"] where rest.hasPrefix(host) { return String(rest.dropFirst(host.count)) }
        }
        return doi.hasPrefix("doi:") ? String(doi.dropFirst(4).drop(while: \.isWhitespace)) : doi
    }

    /// Whether anything at all has this name, on a disk that may not tell capitals apart.
    private func isTaken(_ key: String, but own: String? = nil) throws -> Bool {
        try FileManager.default.contentsOfDirectory(atPath: root.path)
            .contains { $0 != own && $0.lowercased() == key.lowercased() }
    }

    // MARK: Renaming

    /// What a rename will do, found without changing anything.
    private struct RenamePlan {
        let paper: PaperRecord
        /// The other papers whose notes have to change.
        let linking: [String]
        /// The paper's own note among them.
        let links: Int
    }

    /// How many links `rename` would change now, the note's own among them. Refuses what
    /// `rename` would refuse, and changes nothing.
    public func linkCount(renaming key: String, to new: String) throws -> Int {
        try ensureLoaded()
        return Self.isSame(key, new) ? 0 : try planRename(key, to: new).links
    }

    /// Everything that can be known to fail does so here, before the first write.
    private func planRename(_ key: String, to new: String) throws -> RenamePlan {
        guard CitationKey.isValid(new) else { throw LibraryError.invalidKey(new) }
        let names = try folderNames()
        refresh(names.symmetricDifference(records.keys))
        let paper = try current(key, renamedTo: new)
        guard try !isTaken(new, but: key) else { throw LibraryError.keyTaken(new) }
        let newNote = new + ".md"
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: key).path)
        if files.contains(where: { $0 != paper.noteName && $0.lowercased() == newNote.lowercased() }) {
            throw LibraryError.keyTaken(newNote)
        }
        try Self.refuse(PaperFiles.entry, if: paper.entryProblem)
        try renameEntry(of: key, to: new, isTrial: true)
        try Self.refuse(paper.noteName, if: paper.noteProblem)
        try paper.checkNoteIsThere()

        var links = try countLinks(from: key, to: new, in: paper.noteName, of: key)
        if paper.stamps[paper.noteName] != nil, access(file(paper.noteName, of: key).path, W_OK) != 0 {
            throw LibraryError.notWritable(paper.noteName)
        }
        var linking: [String] = []
        for (other, record) in records.sorted(by: { $0.key < $1.key }) where other != key {
            let count = try countLinks(from: key, to: new, in: record.noteFile, of: other)
            guard count > 0 else { continue }
            try record.checkNoteIsThere()
            guard access(file(record.noteName, of: other).path, W_OK) == 0 else {
                throw LibraryError.notWritable(record.noteName)
            }
            links += count
            linking.append(other)
        }
        return RenamePlan(paper: paper, linking: linking, links: links)
    }

    /// Gives a paper a new key, and changes every link to it in the library's notes.
    ///
    /// The folder is moved last. Until then the paper loads under its old key, and since the
    /// entry changes first, it says that a rename is not finished. Each step passes over what
    /// is already done, so the same call finishes it.
    /// - Returns: how many links changed, the note's own among them.
    public func rename(_ key: String, to new: String) throws -> Int {
        try ensureLoaded()
        guard !Self.isSame(key, new) else { return 0 }
        let plan = try planRename(key, to: new)
        let noteName = plan.paper.noteName
        let folder = root.appending(path: key)

        var changed = Set(plan.linking)
        changed.formUnion([key, new])
        defer {
            refresh(changed)
            updateBibliography()
        }
        try renameEntry(of: key, to: new)
        var count = 0
        for other in plan.linking { count += try editNote(of: other) { note, _ in note.renameLinks(from: key, to: new) } }
        if plan.paper.stamps[noteName] != nil {
            count += try editNote(of: key, renamedTo: new) { note, record in
                let count = note.renameLinks(from: key, to: new)
                // The rest of the app's YAML changes with the citekey.
                if note.hasYAML, record.entryProblem == nil {
                    var reference = record.paper.reference
                    reference.key = new
                    note.setFields(from: reference, groups: note.groups)
                }
                return count
            }
            if noteName != new + ".md" {
                try SafeFile.move(folder.appending(path: noteName), to: folder.appending(path: new + ".md"))
            }
        }
        try SafeFile.move(folder, to: root.appending(path: new))
        return count
    }

    /// - Parameter isTrial: finds out whether it can be done, and writes nothing.
    private func renameEntry(of key: String, to new: String, isTrial: Bool = false) throws {
        try retrying(PaperFiles.entry) {
            let record = try current(key, renamedTo: new)
            try rewrite(PaperFiles.entry, of: record) { data in
                guard let data, let own = record.entryPlace else { throw SafeFile.ChangedMeanwhile() }
                let renamed = try EntryFile(data).renamed(own, to: new)
                return isTrial ? data : renamed
            }
        }
    }

    /// What the rename will change in one note. Throws if the note names the paper but cannot be read.
    private func countLinks(from key: String, to new: String, in name: String, of other: String) throws -> Int {
        guard let data = try SafeFile.read(file(name, of: other)) else { return 0 }
        let names = KeyLinks.forms(of: key).flatMap { [$0, KeyLinks.encoded($0)] }
        guard names.contains(where: { data.range(of: Data($0.utf8)) != nil }) else { return 0 }
        guard var note = try? PaperRecord.note(from: data) else {
            throw LibraryError.unreadable(file: name, why: "It names \(key) but is not UTF-8 text.")
        }
        return note.renameLinks(from: key, to: new)
    }
}
