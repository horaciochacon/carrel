import Foundation

/// Changes to the files of one paper.
extension LibraryStore {
    // MARK: Changing one file

    /// Makes a change again when the file was changed by someone else in the meantime.
    func retrying<T>(_ file: String, _ change: () throws -> T) throws -> T {
        for _ in 0..<5 {
            do { return try change() } catch is SafeFile.ChangedMeanwhile { continue }
        }
        throw LibraryError.busy(file)
    }

    /// Writes unless the file already says so.
    /// - Parameter new: makes the new contents from those that `record` was read from.
    func rewrite(_ name: String, of record: PaperRecord, _ new: (Data?) throws -> Data) throws {
        let url = file(name, of: record.paper.id)
        let old = try SafeFile.read(url)
        let digest = record.stamps[name]?.digest
        guard old.map(SafeFile.digest) == digest else { throw SafeFile.ChangedMeanwhile() }
        let data = try new(old)
        if data != old { try SafeFile.write(data, to: url, replacing: digest) }
    }

    /// A file that could not be read is not written to.
    static func refuse(_ file: String, if problem: String?) throws(LibraryError) {
        if let problem { throw .unreadable(file: file, why: problem) }
    }

    /// The paper's highlights. A file that is gone says nothing about which the user wants, so then
    /// they are those that the store last read.
    func highlights(of record: PaperRecord) -> [Highlight] {
        if record.stamps[PaperFiles.highlights] != nil { return record.paper.highlights }
        return records[record.paper.id]?.paper.highlights ?? []
    }

    /// - Parameters:
    ///   - none: what to give back when there is no note, instead of making one.
    ///   - change: gets the note as it is now, or a new one when there is none.
    func editNote<T>(
        of key: String, renamedTo new: String? = nil, orNone none: T? = nil, _ change: (inout NoteFile, PaperRecord) throws -> T
    ) throws -> T {
        try retrying(key + ".md") {
            let record = try current(key, renamedTo: new)
            let name = record.noteName
            try Self.refuse(name, if: record.noteProblem)
            try record.checkNoteIsThere()
            let url = file(name, of: key)
            let data = try SafeFile.read(url)
            guard data.map(SafeFile.digest) == record.stamps[name]?.digest else { throw SafeFile.ChangedMeanwhile() }
            if data == nil, let none { return none }
            var note = try data.map(PaperRecord.note) ?? NoteFile.new(for: record.paper.reference, groups: [])
            let before = Data(note.text.utf8)
            let result = try change(&note, record)
            let after = Data(note.text.utf8)
            if after != before { try SafeFile.write(after, to: url, replacing: record.stamps[name]?.digest) }
            return result
        }
    }

    /// - Parameter known: what stands in for a file that is gone; else what the store last read.
    func editHighlights(
        of key: String, orFrom known: [Highlight]? = nil, _ change: ([Highlight]) -> [Highlight]
    ) throws {
        try retrying(PaperFiles.highlights) {
            let record = try current(key)
            try Self.refuse(PaperFiles.highlights, if: record.highlightsProblem)
            let isMissing = record.stamps[PaperFiles.highlights] == nil
            let stored = (isMissing ? known : nil) ?? highlights(of: record)
            let new = change(stored)
            if isMissing && new.isEmpty { return }
            try rewrite(PaperFiles.highlights, of: record) { try PaperFiles.encode(new, keeping: $0) }
        }
    }

    func editParts(of key: String, _ change: (inout [PDFPart]) -> Void) throws {
        try editManifest(of: key) { change(&$0.pdfs) }
    }

    /// Remembers that the open archives have told all they have for the paper with that DOI.
    public func setSearched(_ doi: String, of key: String) throws {
        try ensureLoaded()
        // A folder without a paper.json is known by its PDFs. With one, those put there later would not be seen.
        guard try current(key).stamps[PaperFiles.manifest] != nil else { return }
        try editManifest(of: key) { $0.searched = doi }
    }

    func editManifest(of key: String, _ change: (inout PaperFiles.Manifest) -> Void) throws {
        try retrying(PaperFiles.manifest) {
            let record = try current(key)
            try Self.refuse(PaperFiles.manifest, if: record.manifestProblem)
            var manifest = PaperFiles.Manifest(record.paper)
            change(&manifest)
            try rewrite(PaperFiles.manifest, of: record) { try PaperFiles.encode(manifest, keeping: $0) }
        }
    }

    // MARK: Highlights, thoughts and groups

    /// Makes the difference between `was` and `h` on what the file holds now, so highlights that
    /// the caller has not seen stay. One that the caller changed is stored even if it was
    /// removed outside. The note is never touched: remove a highlight's thought first.
    /// - Parameter was: the list the change started from.
    public func setHighlights(_ h: [Highlight], was: [Highlight], in key: String) throws {
        defer { refresh([key]) }
        try editHighlights(of: key, orFrom: was) { stored in
            Merge.apply(from: was, to: h, on: stored, id: \.id) {
                // To == an accent and its decomposed form are the same.
                $0 == $1 && $0.text.utf8.elementsEqual($1.text.utf8)
            }
        }
    }

    /// - Parameters:
    ///   - t: nil or blank to remove the thought.
    ///   - was: the thought the change started from. If the note says something else by now,
    ///     both are kept.
    public func setThought(_ t: String?, for id: String, in key: String, was: String?) throws -> ThoughtSave {
        defer { refresh([key]) }
        let typed = NoteFile.trimmed(t)
        let was = NoteFile.trimmed(was)
        return try editNote(of: key) { note, record in
            let stored = note.thoughts[id]
            let (highlight, label) = try self.highlight(
                id, of: record, isRewording: typed != nil && stored != nil)
            var new = typed
            var isBoth = false
            if let stored, !Self.isSame(stored, was), !Self.isSame(stored, typed) {
                new = typed.map { "\($0)\n\nAlso changed outside Carrel:\n\n\(stored)" } ?? stored
                isBoth = true
            }
            if !Self.isSame(new, stored) {
                note.setThought(new, for: highlight, partLabel: label, key: key, order: record.paper.readingOrder)
            }
            return isBoth ? .keptBoth(note.thoughts[id] ?? new ?? "") : .saved
        }
    }

    /// - Parameter isRewording: only the words under an existing quote change. The quote stays,
    ///   so nothing about the highlight itself is needed.
    /// - Parameter mayBeGone: for words that must be kept though their highlight is not there.
    private func highlight(
        _ id: String, of record: PaperRecord, isRewording: Bool, mayBeGone: Bool = false
    ) throws -> (Highlight, String?) {
        guard let highlight = record.paper.highlights.first(where: { $0.id == id }) else {
            let why = record.highlightsProblem ?? ""
            guard mayBeGone || !why.isEmpty else { throw LibraryError.unknownHighlight(id) }
            guard isRewording else { throw LibraryError.unreadable(file: PaperFiles.highlights, why: why) }
            let unknown = Highlight(
                id: id, part: PDFPart.mainID, page: 0, rects: [], start: nil, length: nil, colour: 1, text: "",
                created: Date(timeIntervalSinceReferenceDate: 0))
            return (unknown, nil)
        }
        return (highlight, Self.label(of: highlight.part, in: record))
    }

    static func isSame(_ one: String?, _ other: String?) -> Bool {
        one.map { Data($0.utf8) } == other.map { Data($0.utf8) }
    }

    /// Makes the difference between `was` and `g` on what the note says now, so groups given or
    /// taken away outside stay so.
    /// - Parameter was: the groups the change started from.
    public func setGroups(_ g: [String], was: [String], of key: String) throws {
        defer { refresh([key]) }
        try editNote(of: key) { note, record in
            try Self.checkFields(of: note, record)
            let stored = note.groups
            let groups = Merge.apply(from: was, to: g, on: stored, id: \.self) { $0.utf8.elementsEqual($1.utf8) }
            note.setFields(from: record.paper.reference, groups: groups)
        }
    }

    /// Refuses to change a note's YAML if it cannot be made whole.
    private static func checkFields(of note: NoteFile, _ record: PaperRecord) throws {
        // The note's title and authors come from the entry too.
        try refuse(PaperFiles.entry, if: record.entryProblem)
        try refuse(record.noteName, if: note.yamlProblem)
    }

    /// Like `setGroups`, for the fields that hold tags. All of them change, or none.
    public func setTags(_ changes: [TagChange], of key: String) throws {
        defer { refresh([key]) }
        try editNote(of: key) { note, record in
            try Self.checkFields(of: note, record)
            if let wrong = changes.first(where: { NoteFile.ownFields.contains($0.name) || !note.holdsOnlyTexts($0.name) }) {
                throw LibraryError.unreadable(file: record.noteName, why: "“\(wrong.name)” holds something other than tags.")
            }
            note.setFields(from: record.paper.reference, groups: note.groups)
            let stored = note.properties
            // A new field goes right below the app's own, so the last comes first.
            for change in changes.reversed() {
                if change.isSingle {
                    note.set(.text(change.now.last ?? ""), for: change.name)
                } else {
                    let now = Merge.apply(from: change.was, to: change.now, on: stored[change.name]?.values ?? [], id: \.self) {
                        $0.utf8.elementsEqual($1.utf8)
                    }
                    note.set(.list(now), for: change.name)
                }
            }
        }
    }

    // MARK: A note that is not in its place

    /// Gives the one file that holds the paper's words the name of its note again.
    public func takeNoteBack(in key: String) throws {
        defer { refresh([key]) }
        let record = try current(key)
        if record.paper.note == .there { return }
        guard case .elsewhere(let names) = record.paper.note, names.count == 1 else {
            throw LibraryError.noteNotThere(file: record.noteName, record.paper.note)
        }
        // Never onto a file that is there.
        try SafeFile.move(file(names[0], of: key), to: file(record.noteName, of: key))
    }

    /// Begins a new note in place of one that is gone, with the thoughts and groups it had.
    public func startNote(in key: String) throws {
        defer { refresh([key]) }
        let record = try current(key)
        if record.paper.note == .there { return }
        guard record.paper.note == .missing else {
            throw LibraryError.noteNotThere(file: record.noteName, record.paper.note)
        }
        let paper = record.paper, order = paper.readingOrder
        var note = NoteFile.new(for: paper.reference, groups: paper.groups)
        for (name, property) in paper.properties.sorted(by: { $0.key > $1.key }) { note.set(property, for: name) }
        for id in order + paper.thoughts.keys.filter({ !order.contains($0) }).sorted() {
            guard let words = paper.thoughts[id] else { continue }
            let (highlight, label) = try highlight(id, of: record, isRewording: true, mayBeGone: true)
            note.setThought(words, for: highlight, partLabel: label, key: key, order: order)
        }
        try SafeFile.write(Data(note.text.utf8), to: file(record.noteName, of: key), replacing: nil)
    }
}
