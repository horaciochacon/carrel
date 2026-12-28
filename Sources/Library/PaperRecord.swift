import CryptoKit
import Foundation

/// One paper's folder as last read.
struct PaperRecord: Sendable {
    /// Tells one state of a file from another.
    enum Stamp: Equatable, Sendable {
        case contents(SafeFile.Digest)
        /// PDFs are large and never written, so their outside is enough.
        case outside(size: Int64, seconds: Int, nanoseconds: Int, inode: UInt64)
        case unreadable

        var digest: SafeFile.Digest? {
            if case .contents(let digest) = self { return digest }
            return nil
        }
    }

    private(set) var paper: Paper
    /// The note's file name.
    private(set) var noteName: String
    /// By file name; a file that is not there has none.
    private(set) var stamps: [String: Stamp] = [:]
    /// Which reference in `entry.bib` is the paper's.
    private(set) var entryPlace: Int?
    // Why the app must not write to a file.
    private(set) var entryProblem: String?
    private(set) var manifestProblem: String?
    private(set) var highlightsProblem: String?
    private(set) var noteProblem: String?
    /// Since when a note that was there is gone.
    private var noteGoneSince: ContinuousClock.Instant?
    /// How long another program may take to put a new file where it took the old one away.
    static let patience = Duration.seconds(2)

    /// The file with the paper's thoughts, also when it has lost its name.
    var noteFile: String {
        if case .elsewhere(let names) = paper.note, names.count == 1 { return names[0] }
        return noteName
    }

    /// Reads the folder and writes nothing.
    /// - Parameters:
    ///   - previous: where a file has become unreadable, what it held before is still shown.
    ///   - new: the key a rename under way is giving the paper.
    /// - Returns: nil when the folder holds no paper.
    init?(_ key: String, in root: URL, previous: PaperRecord?, renamedTo new: String? = nil) {
        let folder = root.appending(path: key)
        var stamps: [String: Stamp] = [:]
        func read(_ name: String) throws(PaperFiles.Unusable) -> Data? {
            do {
                let data = try SafeFile.read(folder.appending(path: name))
                stamps[name] = data.map { .contents(SafeFile.digest($0)) }
                return data
            } catch {
                stamps[name] = .unreadable
                throw PaperFiles.Unusable(why: "It cannot be opened.")
            }
        }

        var entry: EntryFile?
        do {
            entry = try read(PaperFiles.entry).map { data throws(PaperFiles.Unusable) in try EntryFile(data) }
            if entry == nil { entryProblem = "\(PaperFiles.entry) is missing." }
        } catch {
            entryProblem = error.why.contains(PaperFiles.entry) ? error.why : "\(PaperFiles.entry): \(error.why)"
        }

        var problems: [String] = []
        var manifest: PaperFiles.Manifest?
        do {
            manifest = try read(PaperFiles.manifest).map { data throws(PaperFiles.Unusable) in
                try PaperFiles.manifest(from: data)
            }
        } catch {
            manifestProblem = error.why
            problems.append("\(PaperFiles.manifest) cannot be read. \(error.why)")
            manifest = previous.map { PaperFiles.Manifest($0.paper) }
        }
        var parts = manifest?.pdfs ?? []
        var leftovers: [(file: String, original: String)] = []
        if manifest == nil {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            parts = Self.parts(among: files)
            leftovers = files.sorted().compactMap { file in Self.replaced(file).map { (file, $0) } }
        } else {
            // Listing every folder would make up a tenth of the time to launch.
            for part in parts { leftovers += Self.leftovers(of: part, in: folder) }
        }
        for part in parts {
            stamps[part.file] = Self.outside(of: folder.appending(path: part.file))
            if stamps[part.file] == nil { problems.append("\(part.file) is missing from the paper's folder.") }
        }
        for original in parts.compactMap(\.original) { stamps[original] = Self.outside(of: folder.appending(path: original)) }
        for (file, original) in leftovers where !parts.contains(where: { $0.file == file }) {
            stamps[file] = Self.outside(of: folder.appending(path: file))
            problems.append(
                "“\(file)” was left behind when \(original) was being replaced. "
                    + "Delete it if \(original) is as you want it. If not, give it the name \(original).")
        }

        var highlights: [Highlight] = []
        do {
            highlights =
                try read(PaperFiles.highlights).map { data throws(PaperFiles.Unusable) in
                    try PaperFiles.highlights(from: data)
                } ?? []
        } catch {
            highlightsProblem = error.why
            problems.append("\(PaperFiles.highlights) cannot be read. \(error.why)")
            highlights = previous?.paper.highlights ?? []
        }

        // Without its reference it is still a paper, if the app's own files are there.
        guard Self.own.contains(where: { stamps[$0] != nil }) else { return nil }

        noteName = key + ".md"
        var note: NoteFile?
        do {
            note = try read(noteName).map(Self.note)
            if note == nil, let entry, !entry.references.contains(where: { $0.key == key }) {
                // A rename in Finder, or one cut short, leaves the note under the entry's key.
                let names = Set(entry.references.map(\.key)).filter(CitationKey.canNameFolder).map { $0 + ".md" }
                var found: [(name: String, note: NoteFile)] = []
                // The rename under way says which one it is. If that one is not there, the paper has
                // no note, and any other is on another reference.
                let own = new.map { $0 + ".md" }.flatMap { names.contains($0) ? $0 : nil }
                for name in own.map({ [$0] }) ?? names.sorted() {
                    if let other = try read(name).map(Self.note) { found.append((name, other)) }
                }
                if found.count > 1 {
                    // The user may keep notes on the other references too.
                    let ids = Set(highlights.map(\.id))
                    found = found.filter { !ids.isDisjoint(with: $0.note.thoughts.keys) }
                }
                if found.count == 1 { (noteName, note) = (found[0].name, found[0].note) }
            }
        } catch {
            noteProblem = error.why
            problems.append("\(noteName) cannot be read. \(error.why)")
        }
        var said = note?.reading
        if let problem = said?.problem { problems.append("\(noteName): \(problem)") }
        var place = NotePlace.there
        if note == nil, noteProblem == nil {
            noteGoneSince = previous?.noteGoneSince
            // One still there was taken for the paper's until a rename said that it is not.
            if let previous, previous.stamps[previous.noteName] != nil,
                Self.outside(of: folder.appending(path: previous.noteName)) == nil
            {
                noteGoneSince = noteGoneSince ?? .now
            }
            // It had lost its name before Carrel started. Only when its file goes is there anything to wait for.
            if case .elsewhere(let names) = previous?.paper.note {
                let isThere = names.contains { Self.outside(of: folder.appending(path: $0)) != nil }
                noteGoneSince = noteGoneSince ?? (isThere ? .now - Self.patience : .now)
            }
            if let noteGoneSince, .now - noteGoneSince < Self.patience {
                place = .away
            } else {
                // Only now, as listing every folder would hold up the launch.
                let ids = Set(highlights.map(\.id))
                let others = Self.notes(in: folder, besides: noteName).compactMap { name in
                    (try? read(name).map(Self.note)).map { (name: name, note: $0) }
                }
                var own = others.filter { !ids.isDisjoint(with: $0.note.thoughts.keys) }
                if own.isEmpty { own = others.filter { $0.note.citekey == key } }
                // The rest are not the paper's.
                for other in others where !own.contains(where: { $0.name == other.name }) { stamps[other.name] = nil }
                if !own.isEmpty {
                    place = .elsewhere(own.map(\.name))
                    // Found. Should this one go too, the wait begins anew.
                    noteGoneSince = nil
                } else if noteGoneSince != nil {
                    place = .missing
                }
                if own.count == 1 { said = own[0].note.reading }
            }
            if let problem = place.problem(with: noteName) { problems.append(problem) }
        }
        // What it said last, rather than as if it had never said anything.
        let known = noteProblem != nil || place != .there ? previous?.paper : nil

        var reference = previous?.paper.reference ?? Reference(type: "misc", key: key, fields: [:])
        var entryNotes: [String] = []
        if let entry {
            let isPlain = entry.references.count == 1
            let noteKey = isPlain ? nil : noteName == key + ".md" ? said?.citekey : String(noteName.dropLast(3))
            entryPlace = entry.own(folder: key, note: noteKey, renamedTo: new)
            let count = entry.references.count
            if let entryPlace {
                reference = entry.references[entryPlace]
                let entryKey = reference.key
                // The folder's name is what every link and file name goes by.
                reference.key = key
                if entryKey != key {
                    entryNotes.append(
                        "\(PaperFiles.entry) gives the key \(entryKey), but the paper's folder is \(key). "
                            + "Rename the paper to \(entryKey), or change the key in the file back.")
                }
                if count > 1 {
                    entryNotes.append("\(PaperFiles.entry) holds \(count) references. Only \(entryKey) is used.")
                }
            } else {
                let keys = entry.references.map(\.key).joined(separator: ", ")
                entryProblem =
                    "\(PaperFiles.entry) holds \(count) references and none has the paper's key \(key). It has: \(keys). "
                    + "If a rename was cut short, rename the paper to its new key again. "
                    + "If not, give its own reference the key \(key)."
            }
        }
        if let entryProblem { entryNotes.append("The reference cannot be read. \(entryProblem)") }
        problems = entryNotes + problems

        paper = Paper(
            reference: reference, parts: parts, highlights: highlights, thoughts: said?.thoughts ?? known?.thoughts ?? [:],
            groups: said?.groups ?? known?.groups ?? [], properties: said?.properties ?? known?.properties ?? [:], note: place,
            added: manifest?.added ?? Self.created(folder), problems: problems, searched: manifest?.searched, source: manifest?.source)
        self.stamps = stamps
    }

    /// Without its note in place, a paper takes no words.
    func checkNoteIsThere() throws(LibraryError) {
        if paper.note != .there { throw .noteNotThere(file: noteName, paper.note) }
    }

    private static func notes(in folder: URL, besides own: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".md") && $0 != own }.sorted()
    }

    static func note(from data: Data) throws(PaperFiles.Unusable) -> NoteFile {
        guard let text = String(validating: data, as: UTF8.self) else {
            throw PaperFiles.Unusable(why: "It is not UTF-8 text.")
        }
        return NoteFile(text: text)
    }

    /// Whether a file that had something in it is gone or empty: for a moment, when another
    /// program is replacing it, or for good.
    func lacksAFile(of previous: PaperRecord) -> Bool {
        [PaperFiles.entry, PaperFiles.manifest, PaperFiles.highlights, previous.noteName].contains { name in
            guard let before = previous.stamps[name], before != .contents(SafeFile.emptyDigest) else { return false }
            // The note may have gone to its new name.
            let now = stamps[name == previous.noteName ? noteName : name]
            return now == nil || now == .contents(SafeFile.emptyDigest)
        }
    }

    private static let own = [PaperFiles.entry, PaperFiles.manifest, PaperFiles.highlights]

    /// Whether there is anything in the folder that only a paper has.
    static func isPaper(_ folder: URL) -> Bool {
        own.contains { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
    }

    // MARK: PDFs

    /// Another part that names the same file, as two names that differ only by capitals, or by
    /// "ß" and "ss", do on most Macs.
    func sharer(of part: PDFPart) -> PDFPart? {
        guard let file = stamps[part.file] else { return nil }
        return paper.parts.first { $0.id != part.id && stamps[$0.file] == file }
    }

    /// The name a PDF has on its way to the Trash. The user can see it, should the app stop
    /// before it is there.
    static func replacedName(of part: PDFPart, number: Int) -> String {
        "\(part.file.dropLast(4)) (replaced\(number == 1 ? "" : " \(number)")).pdf"
    }

    private static func leftovers(of part: PDFPart, in folder: URL) -> [(file: String, original: String)] {
        var found: [(file: String, original: String)] = []
        var number = 1
        // The second may outlive the first.
        while number <= max(2, found.count + 1) {
            let name = replacedName(of: part, number: number)
            if outside(of: folder.appending(path: name)) != nil { found.append((name, part.file)) }
            number += 1
        }
        return found
    }

    /// `main.pdf` for "main (replaced).pdf" or "main (replaced 2).pdf".
    private static func replaced(_ file: String) -> String? {
        guard file.hasSuffix(").pdf"), let mark = file.range(of: " (replaced", options: .backwards) else { return nil }
        let number = file[mark.upperBound...].dropLast(").pdf".count)
        guard number.isEmpty || number.first == " " && Int(number.dropFirst()) != nil else { return nil }
        return file[..<mark.lowerBound] + ".pdf"
    }

    /// The PDFs of a paper without `paper.json`, the main text first.
    private static func parts(among names: [String]) -> [PDFPart] {
        names.filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".pdf") && replaced($0) == nil }
            .sorted { ($0 != "main.pdf" ? 1 : 0, $0) < ($1 != "main.pdf" ? 1 : 0, $1) }
            .map { name in
                let id = String(name.dropLast(4))
                let words = id.replacingOccurrences(of: "-", with: " ")
                return PDFPart(
                    id: id, file: name, label: id == PDFPart.mainID ? "Main text" : words.prefix(1).uppercased() + words.dropFirst())
            }
    }

    private static func created(_ folder: URL) -> Date {
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder.path)
        return attributes?[.creationDate] as? Date ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    static func outside(of file: URL) -> Stamp? {
        var info = stat()
        guard stat(file.path, &info) == 0 else { return nil }
        return .outside(
            size: info.st_size, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec,
            inode: info.st_ino)
    }
}
