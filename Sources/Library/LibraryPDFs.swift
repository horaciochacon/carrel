import Foundation

/// A paper's PDFs, and the files that go with them.
extension LibraryStore {
    /// - Parameter original: the Word file that the PDF was made from. It is kept beside the PDF, under the same name.
    public func addPDF(_ file: URL, label: String, original: URL? = nil, to key: String) throws -> PDFPart {
        defer { refresh([key]) }
        let record = try current(key)
        try Self.refuse(PaperFiles.manifest, if: record.manifestProblem)
        func isSame(_ one: URL, _ name: String) -> Bool {
            FileManager.default.contentsEqual(atPath: one.resolvingSymlinksInPath().path, andPath: self.file(name, of: key).path)
        }
        for part in record.paper.parts {
            if isSame(file, part.file) { return part }
            // Two PDFs of one Word file differ, as each says when it was made.
            if let original, let own = part.original, isSame(original, own) {
                // Its PDF may have gone, and comes back in its place.
                let place = url(of: part, in: key)
                if !FileManager.default.fileExists(atPath: place.path) {
                    let copy = try SafeFile.copy(file, into: root.appending(path: key))
                    defer { try? FileManager.default.removeItem(at: copy) }
                    try SafeFile.move(copy, to: place)
                }
                return part
            }
        }
        let size = try original?.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize
        let folder = root.appending(path: key)
        if let original, !PaperFiles.isOriginal(original.lastPathComponent) { throw LibraryError.notAFile(original.lastPathComponent) }
        var coming = [(copy: try SafeFile.copy(file, into: folder), type: "pdf")]
        defer { coming.forEach { try? FileManager.default.removeItem(at: $0.copy) } }
        if let original { coming.append((try SafeFile.copy(original, into: folder), original.pathExtension.lowercased())) }
        /// Those in their place, with what they were then.
        var placed: [(file: URL, stamp: PaperRecord.Stamp?)] = []
        func takeBack() {
            for (file, stamp) in placed { if let stamp { _ = Self.discard(file, ifStill: stamp) } }
            placed = []
        }

        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        // Names that differ only by capitals are one file on most Macs.
        let taken = Set(record.paper.parts.map { $0.id.lowercased() })
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).map { $0.lowercased() })
        let base = Self.partID(for: label)
        var id = base, number = 2
        while true {
            let names = coming.map { "\(id).\($0.type)" }
            if !taken.contains(id), files.isDisjoint(with: names) {
                do {
                    // The PDF last, since a folder without a paper.json is known by its PDFs.
                    for (part, name) in zip(coming, names).reversed() {
                        let stamp = PaperRecord.outside(of: part.copy)
                        try SafeFile.move(part.copy, to: folder.appending(path: name))
                        placed.append((folder.appending(path: name), stamp))
                    }
                    break
                } catch LibraryError.keyTaken {
                    // A file the user put there just now. Both go on to another name together.
                    do {
                        while let (file, _) = placed.last, let place = coming.firstIndex(where: { $0.type == file.pathExtension }) {
                            try SafeFile.move(file, to: coming[place].copy)
                            placed.removeLast()
                        }
                    } catch {
                        takeBack()
                        throw error
                    }
                } catch {
                    takeBack()
                    throw error
                }
            }
            id = "\(base)-\(number)"
            number += 1
        }
        let part = PDFPart(
            id: id, file: id + ".pdf", label: label.isEmpty ? "PDF" : label, original: coming.count > 1 ? "\(id).\(coming[1].type)" : nil,
            originalSize: size)
        do {
            try editParts(of: key) { parts in
                // Without a paper.json the new file has already been found in the folder.
                parts.removeAll { $0.file == part.file }
                // The paper comes first, also when an appendix was there before it.
                if part.isMain { parts.insert(part, at: 0) } else { parts.append(part) }
            }
        } catch {
            takeBack()
            throw error
        }
        return part
    }

    /// "Appendix B" becomes `appendix-b`, which names the file and stands in links.
    private static func partID(for label: String) -> String {
        let words = CitationKey.asciiFold(label).lowercased().split { !($0.isLetter || $0.isNumber) }
        let id = words.joined(separator: "-")
        if id == "main-text" { return PDFPart.mainID }
        return id.isEmpty ? "pdf" : String(id.prefix(60))
    }

    /// Links in the note that already show the old label keep it. A blank label changes nothing.
    public func renamePDF(_ part: String, to label: String, in key: String) throws {
        defer { refresh([key]) }
        let record = try current(key)
        try Self.refuse(PaperFiles.manifest, if: record.manifestProblem)
        guard record.paper.part(part) != nil else { throw LibraryError.unknownPart(part) }
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return }
        try editParts(of: key) { parts in
            for place in parts.indices where parts[place].id == part { parts[place].label = label }
        }
    }

    /// The PDF goes to the Trash, and with it its Word file and a file of its highlights in words. Thoughts on them also
    /// stay in the note. A PDF that another part names too stays for that one.
    public func removePDF(_ part: String, from key: String) throws {
        defer { refresh([key]) }
        let (own, record) = try editablePart(part, of: key)
        for name in [PaperFiles.highlights, PaperFiles.manifest] {
            let path = file(name, of: key).path
            if FileManager.default.fileExists(atPath: path), access(path, W_OK) != 0 { throw LibraryError.notWritable(name) }
        }
        guard access(root.appending(path: key).path, W_OK) == 0 else { throw LibraryError.notWritable(key) }
        // The part leaves paper.json last, so that whatever stops this, the same call finds the
        // part again and finishes. That takes a paper.json, which a folder may lack.
        try editParts(of: key) { _ in }
        // First, so that nothing is gone if it cannot be written.
        var paper = record.paper
        paper.highlights = highlights(of: record)
        let kept = try trashCopy(of: own, in: paper)
        let url = url(of: own, in: key)
        if record.sharer(of: own) == nil, FileManager.default.fileExists(atPath: url.path) { try trash(url) }
        if let original = own.original.map({ file($0, of: key) }), FileManager.default.fileExists(atPath: original.path),
            !record.paper.parts.contains(where: { $0.id != own.id && $0.original?.lowercased() == own.original?.lowercased() })
        {
            try trash(original)
        }
        // One made since then is in no copy, so it stays.
        try editHighlights(of: key) { $0.filter { $0.part != part || !kept.contains($0.id) } }
        // Whatever the archives have, the user does not want it back by itself.
        try editManifest(of: key) { manifest in
            manifest.pdfs.removeAll { $0.id == part }
            manifest.searched = record.paper.reference.doi ?? manifest.searched
        }
    }

    /// - Returns: the ids of the highlights that are in the copy.
    private func trashCopy(of part: PDFPart, in paper: Paper) throws -> Set<String> {
        guard let text = HighlightCopy.text(of: part, in: paper) else { return [] }
        // In the paper's own folder, so that Finder can put it back there.
        var copy = file(HighlightCopy.fileName(of: part, in: paper.id), of: paper.id)
        var number = 2
        while FileManager.default.fileExists(atPath: copy.path) {
            copy = file("\(paper.id) \(part.id) highlights \(number).md", of: paper.id)
            number += 1
        }
        try Data(text.utf8).write(to: copy, options: .withoutOverwriting)
        do {
            try trash(copy)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
        return Set(paper.highlights.filter { $0.part == part.id }.map(\.id))
    }

    /// The old PDF goes to the Trash.
    /// - Parameter relocated: highlights in their new places, and those not found in the new PDF
    ///   with `notFound` set. Those not among them stay as they are.
    public func replacePDF(_ part: String, in key: String, with file: URL, relocated: [Highlight]) throws {
        defer { refresh([key]) }
        let (own, record) = try editablePart(part, of: key)
        // The archives' own would be taken for one that is missing. The PDF counts more than this.
        defer { if let doi = record.paper.reference.doi { try? setSearched(doi, of: key) } }
        let moved = Dictionary(relocated.map { ($0.id, $0) }) { $1 }
        let relocate: ([Highlight]) -> [Highlight] = { stored in
            stored.map { $0.part == part ? moved[$0.id] ?? $0 : $0 }
        }
        let before = Dictionary(highlights(of: record).map { ($0.id, $0) }) { $1 }
        let turned = moved.values.filter { $0.notFound != true && $0.part == part && $0.page != before[$0.id]?.page }
        try checkPages(of: turned, from: before, in: record)
        // Those whose page in the note is the app's own. Only these go back if it comes to that.
        var told: [Highlight] = []
        // Highlights go back one by one, since others may have been added meanwhile.
        func moveBack() {
            let new = Dictionary(told.map { ($0.id, $0) }) { $1 }
            _ = try? setPages(of: told.compactMap { before[$0.id] }, from: new, in: key)
            try? editHighlights(of: key) { $0.map { moved[$0.id] == $0 ? before[$0.id] ?? $0 : $0 } }
        }
        func moveAll() throws {
            try editHighlights(of: key, relocate)
            do { told = try setPages(of: turned, from: before, in: key) } catch {
                moveBack()
                throw error
            }
        }
        let url = url(of: own, in: key)
        let folder = root.appending(path: key)
        if FileManager.default.contentsEqual(atPath: file.resolvingSymlinksInPath().path, andPath: url.path) { return try moveAll() }
        if let other = record.sharer(of: own) {
            throw LibraryError.unreadable(
                file: PaperFiles.manifest,
                why: "“\(own.label)” and “\(other.label)” are the same file, \(other.file). Remove one of them first.")
        }
        let new = try SafeFile.copy(file, into: folder)
        defer { try? FileManager.default.removeItem(at: new) }
        let ours = PaperRecord.outside(of: new)
        guard FileManager.default.fileExists(atPath: url.path) else {
            try SafeFile.move(new, to: url)
            do { return try moveAll() } catch {
                if let ours { _ = Self.discard(url, ifStill: ours) }
                throw error
            }
        }

        var number = 1
        var old: URL { folder.appending(path: PaperRecord.replacedName(of: own, number: number)) }
        while FileManager.default.fileExists(atPath: old.path) { number += 1 }
        try SafeFile.move(url, to: old)
        do {
            try SafeFile.move(new, to: url)
            try moveAll()
            try trash(old)
        } catch {
            // Everything goes back as it was.
            if FileManager.default.fileExists(atPath: old.path) {
                moveBack()
                if FileManager.default.fileExists(atPath: url.path), let ours { _ = Self.discard(url, ifStill: ours) }
                do {
                    try SafeFile.move(old, to: url)
                } catch {
                    let there = PaperRecord.outside(of: url)
                    // Unless another program's file is there now, which is not the app's to take
                    // away, the folder itself no longer lets the app change anything.
                    throw there == nil || there == ours
                        ? LibraryError.notPutBack(file: own.file, kept: old.lastPathComponent)
                        : LibraryError.changedOutside(file: own.file, kept: old.lastPathComponent)
                }
            }
            throw error
        }
    }

    // MARK: Pages in the note

    /// Says in the note where highlights are now.
    /// - Parameter was: where each was, by id.
    /// - Returns: those whose page the note told, in the app's own words.
    private func setPages(of highlights: [Highlight], from was: [String: Highlight], in key: String) throws -> [Highlight] {
        guard !highlights.isEmpty else { return [] }
        return try editNote(of: key, orNone: []) { note, record in Self.setPages(of: highlights, from: was, in: &note, of: record) }
    }

    private static func setPages(
        of highlights: [Highlight], from was: [String: Highlight], in note: inout NoteFile, of record: PaperRecord
    ) -> [Highlight] {
        highlights.filter { highlight in
            guard let old = was[highlight.id] else { return false }
            return note.setPage(highlight.page, insteadOf: old.page, of: highlight, partLabel: label(of: highlight.part, in: record))
        }
    }

    /// Refuses before anything has moved if the note would have to change and cannot.
    private func checkPages(of highlights: [Highlight], from was: [String: Highlight], in record: PaperRecord) throws {
        guard !highlights.isEmpty else { return }
        try Self.refuse(record.noteName, if: record.noteProblem)
        let url = file(record.noteFile, of: record.paper.id)
        guard var note = try SafeFile.read(url).map(PaperRecord.note),
            !Self.setPages(of: highlights, from: was, in: &note, of: record).isEmpty
        else { return }
        try record.checkNoteIsThere()
        guard access(url.path, W_OK) == 0 else { throw LibraryError.notWritable(record.noteName) }
    }

    /// As it stands in links; the main text has none there.
    static func label(of part: String, in record: PaperRecord) -> String? {
        part == PDFPart.mainID ? nil : record.paper.part(part)?.label
    }

    /// Deletes a file that the app put there, and no other: another program may have replaced it.
    /// - Parameter ours: what the file was when the app made it.
    /// - Returns: whether it is gone.
    static func discard(_ file: URL, ifStill ours: PaperRecord.Stamp) -> Bool {
        guard PaperRecord.outside(of: file) == ours else { return false }
        let aside = SafeFile.temporary(in: file.deletingLastPathComponent())
        guard (try? SafeFile.move(file, to: aside)) != nil else { return false }
        // Looked at again out of everybody's reach, since it may have been replaced just before.
        guard PaperRecord.outside(of: aside) == ours else {
            if (try? SafeFile.move(aside, to: file)) == nil {
                let name = "\(file.deletingPathExtension().lastPathComponent) (found \(UUID().uuidString.prefix(8)))"
                try? SafeFile.move(aside, to: file.deletingLastPathComponent().appending(path: "\(name).\(file.pathExtension)"))
            }
            return false
        }
        return (try? FileManager.default.removeItem(at: aside)) != nil
    }

    /// The part, once it is sure that both files that tell of it can be written.
    private func editablePart(_ part: String, of key: String) throws -> (PDFPart, PaperRecord) {
        let record = try current(key)
        try Self.refuse(PaperFiles.manifest, if: record.manifestProblem)
        try Self.refuse(PaperFiles.highlights, if: record.highlightsProblem)
        guard let own = record.paper.part(part) else { throw LibraryError.unknownPart(part) }
        // This finds what could not be written back, while nothing has moved yet.
        _ = try PaperFiles.encode(record.paper.highlights, keeping: SafeFile.read(file(PaperFiles.highlights, of: key)))
        return (own, record)
    }
}
