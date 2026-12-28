import Foundation
import PDFKit
import Support
import Synchronization
import Testing

@testable import Library

// MARK: Helpers

/// A library in a temporary folder with a trash of its own, both gone at the end of the test.
final class Desk: Sendable {
    let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")
    var root: URL { folder.appending(path: "Papers") }
    var bin: URL { folder.appending(path: "Trash") }

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    }

    deinit { removeFolder(folder) }

    func store() -> LibraryStore {
        let bin = bin
        return LibraryStore(root: root) { file in
            try FileManager.default.moveItem(at: file, to: bin.appending(path: file.lastPathComponent))
        }
    }

    func file(_ path: String) -> URL { root.appending(path: path) }
    func data(_ path: String) throws -> Data { try Data(contentsOf: file(path)) }
    func text(_ path: String) throws -> String { String(decoding: try data(path), as: UTF8.self) }
    func write(_ text: String, to path: String) throws { try Data(text.utf8).write(to: file(path)) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: file(path).path) }

    func edit(_ path: String, _ old: String, _ new: String) throws {
        let before = try text(path)
        #expect(before.contains(old))
        try Data(before.replacingOccurrences(of: old, with: new).utf8).write(to: file(path), options: .atomic)
    }

    func pdf(_ words: String = "Some words") throws -> URL {
        let file = folder.appending(path: "\(UUID().uuidString).pdf")
        try SamplePDF.make { _ in words }.write(to: file)
        return file
    }

    /// Every file below the library and what it holds, but for the generated `library.bib`.
    func snapshot() throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) where path != "library.bib" {
            var isFolder: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: file(path).path, isDirectory: &isFolder)
            files[path] = isFolder.boolValue ? Data() : try data(path)
        }
        return files
    }
}

func reference(_ key: String = "xu2020future", title: String = "Future niche", doi: String? = nil) -> Reference {
    var fields = ["author": "Xu, Chi and Kohler, Timothy A.", "title": "{\(title)}", "date": "2020-05-04"]
    fields["doi"] = doi
    return Reference(type: "article", key: key, fields: fields)
}

private func highlight(_ id: String, page: Int = 0, part: String = "main", text: String = "a passage") -> Highlight {
    Highlight(
        id: id, part: part, page: page, rects: [Rect(x: 1.1, y: 2.2, w: 3.3, h: 4.4)], start: 10, length: 9, colour: 2,
        text: text, created: Date())
}

/// Adds up what `changes` yields.
final class Changes: Sendable {
    private let seen = Mutex<[Set<String>]>([])
    private let task = Mutex<Task<Void, Never>?>(nil)

    init(_ store: LibraryStore) {
        let changes = store.changes
        let new = Task { [weak self] in
            for await keys in changes { self?.seen.withLock { $0.append(keys) } }
        }
        task.withLock { $0 = new }
    }

    deinit { task.withLock { $0?.cancel() } }

    var all: [Set<String>] { seen.withLock { $0 } }
    func forget() { seen.withLock { $0 = [] } }
}

/// Longer than the watcher takes to tell of a change.
func settle() async { try? await Task.sleep(for: .milliseconds(isOnSharedMac ? 2_500 : 700)) }

/// A store with one paper that has a PDF and two highlights, the first with a thought.
func onePaper(_ desk: Desk) async throws -> LibraryStore {
    let store = desk.store()
    _ = await store.load()
    _ = try await store.add(reference(), pdf: desk.pdf())
    try await store.setHighlights([highlight("h1"), highlight("h2", page: 1)], was: [], in: "xu2020future")
    #expect(try await store.setThought("old", for: "h1", in: "xu2020future", was: nil) == .saved)
    return store
}

/// A store with one paper of which only the title and year are known.
func barePaper(_ desk: Desk, pdf: URL? = nil) async throws -> LibraryStore {
    let store = desk.store()
    _ = await store.load()
    _ = try await store.add(Reference(type: "article", key: "xu2020niche", fields: ["title": "Niche", "date": "2020"]), pdf: pdf)
    return store
}

/// What a Trash throws that takes nothing.
struct Full: Error {}

// MARK: Every kind of change

@Test func roundTrip() async throws {
    let desk = try Desk()
    let store = desk.store()
    let added = try await store.add(reference(doi: "10.1000/ABC"), pdf: desk.pdf("Main"))
    #expect(added.parts == [PDFPart(id: "main", file: "main.pdf", label: "Main text")])
    let appendix = try await store.addPDF(desk.pdf("More"), label: "Appendix", to: "xu2020future")
    #expect(appendix == PDFPart(id: "appendix", file: "appendix.pdf", label: "Appendix"))
    let marks = [highlight("h1"), highlight("h2", page: 4, part: "appendix", text: "caf\u{65}\u{301} \"x\"")]
    try await store.setHighlights(marks, was: [], in: "xu2020future")
    #expect(try await store.setThought("One\n\n- two", for: "h2", in: "xu2020future", was: nil) == .saved)
    try await store.setGroups(["Aim 2", "Pandemics"], was: [], of: "xu2020future")

    let loaded = await desk.store().load()
    let paper = try #require(loaded.first)
    #expect(loaded.count == 1)
    #expect(await store.paper("xu2020future") == paper)
    #expect(paper.reference == reference(doi: "10.1000/ABC"))
    #expect(paper.parts == added.parts + [appendix])
    #expect(paper.highlights == marks, "dates come back to the last bit")
    #expect(paper.highlights.last.map { Array($0.text.utf8) } == marks.last.map { Array($0.text.utf8) })
    #expect(paper.thoughts == ["h2": "One\n\n- two"])
    #expect(paper.groups == ["Aim 2", "Pandemics"])
    #expect(paper.problems == [] && paper.added == added.added)
    #expect(try desk.text("xu2020future/xu2020future.md").contains("[Appendix, p. 5](carrel://xu2020future/appendix/h2)"))
    #expect(try desk.text("xu2020future/highlights.json").contains(#""version":1"#))
    #expect(try desk.text("xu2020future/paper.json").contains(#""version" : 1"#))
    #expect(store.url(of: appendix, in: "xu2020future").path == desk.file("xu2020future/appendix.pdf").path)
}

@Test func bothVersionsAreKept() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let note = "xu2020future/xu2020future.md"
    try desk.edit(note, "old", "theirs")
    let both = "mine\n\nAlso changed outside Carrel:\n\ntheirs"
    #expect(try await store.setThought("mine", for: "h1", in: "xu2020future", was: "old") == .keptBoth(both))
    #expect(try desk.text(note).contains("^h1\n\n\(both)\n"))
    #expect(await store.paper("xu2020future")?.thoughts["h1"] == both)
    // What came back is what the next save starts from.
    #expect(try await store.setThought("settled\n", for: "h1", in: "xu2020future", was: both) == .saved)
    #expect(try await store.setThought("more", for: "h1", in: "xu2020future", was: "settled\n") == .saved)
}

@Test func libraryBibFollowsEntries() async throws {
    let desk = try Desk()
    let store = desk.store()
    _ = try await store.add(reference("zhu2021heat", title: "Heat"), pdf: nil)
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    #expect(try BibTeX.parse(desk.text("library.bib")).map(\.key) == ["abe2019rain", "zhu2021heat"])
    try desk.edit("zhu2021heat/entry.bib", "Heat", "Heat in cities")
    let titles = ["Rain", "Heat in cities"]
    #expect(try await eventually { try BibTeX.parse(desk.text("library.bib")).map(\.title) == titles })
}

@Test func outsideEditsArrive() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    await settle()
    let changes = Changes(store)
    await settle()
    changes.forget()
    try desk.edit("xu2020future/xu2020future.md", "old", "from the editor")
    #expect(await eventually { changes.all == [["xu2020future"]] })
    #expect(await store.paper("xu2020future")?.thoughts["h1"] == "from the editor")
}

@Test func ownWritesDoNotEcho() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    await settle()
    let changes = Changes(store)
    await settle()
    changes.forget()
    #expect(try await store.setThought("new", for: "h1", in: "xu2020future", was: "old") == .saved)
    await settle()
    #expect(changes.all == [["xu2020future"]])
}

@Test func strayThingsAreIgnored() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let files = FileManager.default
    try desk.write("x", to: ".DS_Store")
    try files.copyItem(at: desk.file("xu2020future"), to: desk.file("xu2020future 2"))
    try files.createDirectory(at: desk.file("empty"), withIntermediateDirectories: true)
    try desk.write("mine", to: "empty/notes.txt")
    try files.copyItem(at: desk.pdf(), to: desk.file("loose.pdf"))
    try desk.write("x", to: "xu2020future/.DS_Store")
    try desk.write("{", to: "xu2020future/highlights 2.json")
    let before = try desk.snapshot()

    let store = desk.store()
    let papers = await store.load()
    #expect(papers.map(\.id) == ["xu2020future"] && papers.first?.problems == [])
    await settle()
    #expect(try desk.snapshot() == before)
    #expect(try BibTeX.parse(desk.text("library.bib")).count == 1)
}

@Test(arguments: [false, true]) func brokenFileStopsWritesToItOnly(loadedBefore: Bool) async throws {
    let desk = try Desk()
    var store = try await onePaper(desk)
    let damaged = Data(#"{"version":1,"highlights":[{"id":"#.utf8)
    try damaged.write(to: desk.file("xu2020future/highlights.json"))
    if !loadedBefore {
        store = desk.store()
        _ = await store.load()
    }
    #expect(await eventually { await store.paper("xu2020future")?.problems.isEmpty == false })
    let paper = try #require(await store.paper("xu2020future"))
    #expect(paper.problems.count == 1 && paper.problems[0].contains("highlights.json"))
    // What was read before the damage still shows.
    #expect(paper.highlights.map(\.id) == (loadedBefore ? ["h1", "h2"] : []))
    #expect(paper.thoughts == ["h1": "old"] && paper.parts.count == 1)

    await #expect(throws: LibraryError.self) { try await store.setHighlights([highlight("h9")], was: [], in: "xu2020future") }
    #expect(try desk.data("xu2020future/highlights.json") == damaged)
    #expect(try await store.setThought("new", for: "h1", in: "xu2020future", was: "old") == .saved)
    #expect(try desk.text("xu2020future/xu2020future.md").contains("^h1\n\nnew\n"))
    if !loadedBefore {
        // The words to take out of the note are not known, so nothing is.
        await #expect(throws: LibraryError.self) {
            try await store.setThought(nil, for: "h1", in: "xu2020future", was: "new")
        }
        await #expect(throws: LibraryError.self) {
            try await store.setThought("x", for: "h2", in: "xu2020future", was: nil)
        }
        #expect(try desk.text("xu2020future/xu2020future.md").contains("^h1\n\nnew\n"))
    }
    #expect(try desk.data("xu2020future/highlights.json") == damaged)
}

@Test func sameDOIAndSamePDF() async throws {
    let desk = try Desk()
    let store = desk.store()
    let pdf = try desk.pdf()
    _ = try await store.add(reference(doi: "10.1000/abc"), pdf: pdf)
    await #expect(throws: LibraryError.alreadyHere("xu2020future")) {
        try await store.add(reference("other2020", doi: "10.1000/ABC"), pdf: nil)
    }
    #expect(!desk.exists("other2020"))
    let same = try await store.addPDF(pdf, label: "Appendix", to: "xu2020future")
    #expect(same.id == "main")
    #expect(await store.paper("xu2020future")?.parts.count == 1)
    #expect(
        try FileManager.default.contentsOfDirectory(atPath: desk.file("xu2020future").path).filter { $0.hasSuffix("pdf") } == ["main.pdf"])
}

@Test func removeGoesToTrash() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.addPDF(desk.pdf("More"), label: "Appendix", to: "xu2020future")
    let before = try desk.snapshot().filter { $0.key.hasPrefix("xu2020future/") }
    #expect(before.keys.filter { $0.hasSuffix(".pdf") }.count == 2)
    try await store.remove("xu2020future")
    for (path, data) in before { #expect(try Data(contentsOf: desk.bin.appending(path: path)) == data) }
    #expect(!desk.exists("xu2020future"))
    #expect(await store.paper("xu2020future") == nil)
    #expect(try BibTeX.parse(desk.text("library.bib")).isEmpty)
}

@Test func renameUpdatesLinksEverywhere() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    _ = try await store.add(reference("zhu2021heat", title: "Heat"), pdf: nil)
    let other = "abe2019rain/abe2019rain.md"
    try desk.write(desk.text(other) + "\nSee [[xu2020future]] and @xu2020future, not @xu2020futures.\n", to: other)
    let untouched = try desk.data("zhu2021heat/zhu2021heat.md")
    let entry = "% mine\r\n@article{ xu2020future ,\n  title={{Future niche}}, author = \"Xu, Chi\",date=2020\n}\ntrailing"
    try desk.write(entry, to: "xu2020future/entry.bib")
    await settle()

    // Two in the other note; the note's own citekey and the link of its one thought.
    #expect(try await store.rename("xu2020future", to: "xu2020niche") == 4)
    #expect(try desk.text(other).contains("See [[xu2020niche]] and @xu2020niche, not @xu2020futures."))
    #expect(!desk.exists("xu2020future") && !desk.exists("xu2020niche/xu2020future.md"))
    #expect(try desk.text("xu2020niche/entry.bib") == entry.replacingOccurrences(of: "xu2020future", with: "xu2020niche"))
    #expect(try desk.data("zhu2021heat/zhu2021heat.md") == untouched)
    #expect(await store.paper("xu2020future") == nil)
    let paper = try #require(await store.paper("xu2020niche"))
    #expect(paper.thoughts == ["h1": "old"] && paper.highlights.count == 2 && paper.problems == [])
    #expect(try desk.text("xu2020niche/xu2020niche.md").contains(#"citekey: "@xu2020niche""#))
    #expect(try BibTeX.parse(desk.text("library.bib")).map(\.key) == ["abe2019rain", "xu2020niche", "zhu2021heat"])
    #expect(await desk.store().load().count == 3)
}

// MARK: Outside edits are never overwritten

@Test func editsNotYetSeenSurviveEverySave() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let note = "xu2020future/xu2020future.md"
    // Each edit is followed at once by a save, before the watcher can tell of it.
    try desk.edit(note, "\n## Highlights", "\nFree words e\u{301}\n\n## Highlights")
    _ = try await store.setThought("second", for: "h2", in: "xu2020future", was: nil)
    #expect(try desk.text(note).utf8.contains("Free words e\u{301}\n\n## Highlights".utf8))

    try desk.edit(note, "groups: []", "groups:\n  - Theirs\nstatus: reading")
    try await store.setGroups(["Mine"], was: [], of: "xu2020future")
    #expect(await store.paper("xu2020future")?.groups == ["Theirs", "Mine"])
    #expect(try desk.text(note).contains("status: reading") && desk.text(note).contains("Free words"))

    var marks = try #require(await store.paper("xu2020future")).highlights
    try PaperFiles.encode(marks + [highlight("outside")]).write(to: desk.file("xu2020future/highlights.json"))
    let was = marks
    marks[0].colour = 5
    try await store.setHighlights([marks[0], highlight("new")], was: was, in: "xu2020future")
    let now = try #require(await store.paper("xu2020future")).highlights
    #expect(now.map(\.id) == ["h1", "outside", "new"] && now[0].colour == 5)
}

@Test func aDeletionOutsideOrHereLosesNoWords() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let note = "xu2020future/xu2020future.md"
    // Changed outside, removed here: the outside words stay.
    try desk.edit(note, "old", "theirs")
    #expect(try await store.setThought(nil, for: "h1", in: "xu2020future", was: "old") == .keptBoth("theirs"))
    #expect(try desk.text(note).contains("\ntheirs\n"))
    // Removed outside, changed here: the words here stay.
    try desk.edit(note, "theirs", "")
    #expect(try await store.setThought("mine", for: "h1", in: "xu2020future", was: "theirs") == .saved)
    #expect(try desk.text(note).contains("\nmine\n"))
    // Removing takes the whole block.
    #expect(try await store.setThought(nil, for: "h1", in: "xu2020future", was: "mine") == .saved)
    #expect(try !desk.text(note).contains("carrel://"))
}

@Test func removingAThoughtOnAnAppendixLeavesNoWordsBehind() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.addPDF(desk.pdf("More"), label: "Appendix B", to: "xu2020future")
    let marks = try #require(await store.paper("xu2020future")).highlights
    try await store.setHighlights(marks + [highlight("a1", page: 2, part: "appendix-b")], was: marks, in: "xu2020future")
    let before = try desk.text("xu2020future/xu2020future.md")
    _ = try await store.setThought("x", for: "a1", in: "xu2020future", was: nil)
    #expect(try desk.text("xu2020future/xu2020future.md").contains("[Appendix B, p. 3]"))
    _ = try await store.setThought(nil, for: "a1", in: "xu2020future", was: "x")
    #expect(try desk.text("xu2020future/xu2020future.md").trimmingCharacters(in: .newlines) == before.trimmingCharacters(in: .newlines))
}

@Test func aThoughtNeedsAStoredHighlight() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.unknownHighlight("nope")) {
        try await store.setThought("x", for: "nope", in: "xu2020future", was: nil)
    }
    await #expect(throws: LibraryError.unknownPaper("nobody")) {
        try await store.setThought("x", for: "h1", in: "nobody", was: nil)
    }
    #expect(try desk.snapshot() == before)
}

@Test func aNoteThatIsNotUTF8IsNeverWritten() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let note = Data("caf\u{e9} and more".unicodeScalars.map { UInt8($0.value) })
    try note.write(to: desk.file("xu2020future/xu2020future.md"))
    let store = desk.store()
    let paper = try #require(await store.load().first)
    #expect(paper.problems.count == 1 && paper.problems[0].contains("xu2020future.md"))
    #expect(paper.highlights.count == 2)
    await #expect(throws: LibraryError.self) { try await store.setThought("x", for: "h1", in: "xu2020future", was: nil) }
    await #expect(throws: LibraryError.self) { try await store.setGroups(["x"], was: [], of: "xu2020future") }
    #expect(try desk.data("xu2020future/xu2020future.md") == note)
}

@Test func yamlThatCannotBeEditedStaysAndIsReported() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let note = "xu2020future/xu2020future.md"
    try desk.edit(note, "groups: []", "groups: [a, b")
    #expect(await eventually { await store.paper("xu2020future")?.problems.isEmpty == false })
    let before = try desk.data(note)
    await #expect(throws: LibraryError.self) { try await store.setGroups(["x"], was: [], of: "xu2020future") }
    #expect(try desk.data(note) == before)
    #expect(try await store.setThought("new", for: "h1", in: "xu2020future", was: "old") == .saved)
}

@Test func watchingNeverWrites() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    try desk.edit("xu2020future/entry.bib", "Future niche", "Another title")
    try desk.write("", to: "abe2019rain/abe2019rain.md")
    try FileManager.default.removeItem(at: desk.file("xu2020future/highlights.json"))
    let before = try desk.snapshot()
    #expect(await eventually { await store.paper("xu2020future")?.reference.title == "Another title" })
    await settle()
    #expect(try desk.snapshot() == before)
}

@Test func aFileThatIsGoneForAMomentIsWaitedFor() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let note = desk.file("xu2020future/xu2020future.md")
    let aside = desk.folder.appending(path: "aside.md")
    try desk.edit("xu2020future/xu2020future.md", "\n## Highlights", "\nFree words\n\n## Highlights")
    try FileManager.default.moveItem(at: note, to: aside)
    // A thread of its own: the other tests keep Swift's busy.
    Thread.detachNewThread {
        Thread.sleep(forTimeInterval: 0.05)
        try? FileManager.default.moveItem(at: aside, to: note)
    }
    _ = try await store.setThought("new", for: "h1", in: "xu2020future", was: "old")
    #expect(!FileManager.default.fileExists(atPath: aside.path))
    let text = try desk.text("xu2020future/xu2020future.md")
    #expect(text.contains("Free words") && text.contains("\nnew\n"))
}

@Test func aSaveKeepsWhatTheFileIs() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    // The note may be a link to a file elsewhere.
    let note = desk.file("xu2020future/xu2020future.md")
    let real = desk.folder.appending(path: "real.md")
    try FileManager.default.moveItem(at: note, to: real)
    try FileManager.default.createSymbolicLink(at: note, withDestinationURL: real)
    let born = Date(timeIntervalSince1970: 1_000_000_000)
    try FileManager.default.setAttributes([.creationDate: born, .posixPermissions: 0o600], ofItemAtPath: real.path)
    _ = try await store.setThought("new", for: "h1", in: "xu2020future", was: "old")
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: note.path) == real.path)
    let attributes = try FileManager.default.attributesOfItem(atPath: real.path)
    #expect(attributes[.creationDate] as? Date == born)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    #expect(try #require(attributes[.modificationDate] as? Date).timeIntervalSinceNow > -60)
    #expect(try String(contentsOf: real, encoding: .utf8).contains("\nnew\n"))
}

@Test func aFileChangedSinceItWasReadIsNotReplaced() throws {
    let desk = try Desk()
    let mine = Data("mine".utf8)
    // The same text to Swift, but not the same bytes.
    try desk.write("caf\u{e9}", to: "note.md")
    let read = SafeFile.digest(Data("cafe\u{301}".utf8))
    #expect(throws: SafeFile.ChangedMeanwhile.self) {
        try SafeFile.write(mine, to: desk.file("note.md"), replacing: read)
    }
    // Made by someone else since it was found missing, and deleted since it was read.
    #expect(throws: SafeFile.ChangedMeanwhile.self) {
        try SafeFile.write(mine, to: desk.file("note.md"), replacing: nil)
    }
    #expect(throws: SafeFile.ChangedMeanwhile.self) {
        try SafeFile.write(mine, to: desk.file("gone.md"), replacing: read)
    }
    #expect(try desk.snapshot() == ["note.md": Data("caf\u{e9}".utf8)])
}

@Test func datesComeBackToTheLastBit() {
    for seconds in [0, 1, 0.1, 788_572_800.123_456_7, 788_572_799.999_999_9, 1_500_000_000.5, -86_400.25] {
        let date = Date(timeIntervalSinceReferenceDate: seconds)
        #expect(Timestamp.date(Timestamp.text(date)) == date)
    }
    #expect(Timestamp.text(Date(timeIntervalSinceReferenceDate: 0.25)) == "2001-01-01T00:00:00.25Z")
    #expect(Timestamp.date("2001-01-01T01:00:00+01:00") == Date(timeIntervalSinceReferenceDate: 0))
    #expect(Timestamp.date("yesterday") == nil)
}

// MARK: References

/// Two papers whose entries cannot be read, and one whose entry can.
private func unreadableEntries(in desk: Desk) async throws {
    let store = desk.store()
    for key in ["abe2019rain", "bo2018wind", "xu2020future"] {
        _ = try await store.add(reference(key, title: "About \(key)"), pdf: nil)
    }
    try desk.write("@article{abe2019rain,\n title = {A},\n title = {B},\n}\n", to: "abe2019rain/entry.bib")
    try desk.write("@article{bo2018wind,\n journaltitle = nowhere,\n}\n", to: "bo2018wind/entry.bib")
}

// In one test, these two crash Swift 6.4.4 when it builds for release.

@Test func anEntryThatCannotBeReadIsNamed() async throws {
    let desk = try Desk()
    try await unreadableEntries(in: desk)
    let store = desk.store()
    let papers = await store.load().sorted { $0.id < $1.id }
    #expect(papers.map(\.id) == ["abe2019rain", "bo2018wind", "xu2020future"])
    #expect(papers[0].problems.count == 1 && papers[0].problems[0].contains("entry.bib, line 3"))
    #expect(papers[1].problems.count == 1 && papers[1].problems[0].contains("nowhere"))
    #expect(papers[2].problems == [])
    #expect(try await eventually { try BibTeX.parse(desk.text("library.bib")).map(\.key) == ["xu2020future"] })
    let bib = try desk.text("library.bib")
    #expect(bib.contains("% Left out") && bib.contains("abe2019rain") && !bib.contains("nowhere"))
}

@Test func anEntryThatCannotBeReadIsLeftAlone() async throws {
    let desk = try Desk()
    try await unreadableEntries(in: desk)
    let before = try desk.snapshot()
    let store = desk.store()
    _ = await store.load()
    // Groups would bring the note's title in step with an entry nobody can read.
    await #expect(throws: LibraryError.self) { try await store.setGroups(["x"], was: [], of: "abe2019rain") }
    await #expect(throws: LibraryError.self) { try await store.rename("abe2019rain", to: "abe2019new") }
    #expect(try desk.snapshot() == before)
}

@Test func theFolderNamesThePaper() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try desk.edit("xu2020future/entry.bib", "{xu2020future,", "{mykey,")
    #expect(await eventually { await store.paper("xu2020future")?.problems.isEmpty == false })
    let paper = try #require(await store.paper("xu2020future"))
    #expect(paper.id == "xu2020future" && paper.problems[0].contains("mykey") && paper.thoughts["h1"] == "old")
    #expect(try await eventually { try BibTeX.parse(desk.text("library.bib")).map(\.key) == ["xu2020future"] })
}

@Test func aLibraryBibOfTheUsersIsNotReplaced() async throws {
    let desk = try Desk()
    let own = "@book{mine2001,\n  title = {Mine},\n}\n"
    try desk.write(own, to: "library.bib")
    let store = desk.store()
    _ = try await store.add(reference(), pdf: nil)
    #expect(try desk.text("library.bib") == own)
    #expect(await store.problems.contains { $0.contains("library.bib") })
}

@Test func addRefusesAKeyThatCannotNameAFolder() async throws {
    let desk = try Desk()
    let store = desk.store()
    _ = try await store.add(reference(), pdf: nil)
    for key in ["", ".hidden", "a/b", "../x", "a b", "a{b", "x.", "library.bib", String(repeating: "a", count: 300)] {
        await #expect(throws: LibraryError.invalidKey(key)) { try await store.add(reference(key), pdf: nil) }
    }
    await #expect(throws: LibraryError.keyTaken("XU2020future")) { try await store.add(reference("XU2020future"), pdf: nil) }
    await #expect(throws: LibraryError.self) {
        try await store.add(reference("b2020", title: "un{balanced"), pdf: nil)
    }
    await #expect(throws: LibraryError.self) {
        try await store.add(reference("c2020"), pdf: desk.folder.appending(path: "absent.pdf"))
    }
    let names = try FileManager.default.contentsOfDirectory(atPath: desk.root.path)
    #expect(Set(names) == ["library.bib", "xu2020future"], "nothing half made is left behind")
}

// MARK: PDFs

@Test func partsGetNamesOfTheirOwn() async throws {
    let desk = try Desk()
    let store = desk.store()
    _ = try await store.add(reference(), pdf: nil)
    // A file the user put there is not one of ours to replace.
    try desk.write("theirs", to: "xu2020future/appendix.pdf")
    let first = try await store.addPDF(desk.pdf("1"), label: "Appendix", to: "xu2020future")
    let main = try await store.addPDF(desk.pdf("2"), label: "Main text", to: "xu2020future")
    let odd = try await store.addPDF(desk.pdf("3"), label: "../É/", to: "xu2020future")
    #expect(first.file == "appendix-2.pdf" && main.id == "main" && odd.file == "e.pdf" && odd.label == "../É/")
    #expect(try desk.text("xu2020future/appendix.pdf") == "theirs")
    #expect(await store.paper("xu2020future")?.parts == [main, first, odd], "the paper comes before its appendix")
}

@Test func removingOnePDFTakesItsHighlights() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let pdf = try desk.pdf("More")
    _ = try await store.addPDF(pdf, label: "Appendix", to: "xu2020future")
    let marks = try #require(await store.paper("xu2020future")).highlights
    try await store.setHighlights(marks + [highlight("a1", part: "appendix")], was: marks, in: "xu2020future")
    try await store.removePDF("appendix", from: "xu2020future")
    let paper = try #require(await store.paper("xu2020future"))
    #expect(paper.parts.map(\.id) == ["main"] && paper.highlights.map(\.id) == ["h1", "h2"] && paper.problems == [])
    #expect(try Data(contentsOf: desk.bin.appending(path: "appendix.pdf")) == Data(contentsOf: pdf))
    await #expect(throws: LibraryError.unknownPart("appendix")) {
        try await store.removePDF("appendix", from: "xu2020future")
    }
}

/// Nothing that the user made goes without a copy.
@Test func highlightsOfARemovedPDFGoToTheTrashInWords() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    var marks = try #require(await store.paper("xu2020future")).highlights
    let was = marks
    marks[0].text = "Heat kills\nmore people"
    marks[0].colour = 3
    marks[1].text = ""
    marks[1].notFound = true
    try await store.setHighlights(marks, was: was, in: "xu2020future")
    try await store.removePDF("main", from: "xu2020future")
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.bin.path).sorted() == ["main.pdf", "xu2020future main highlights.md"])
    let text = try String(contentsOf: desk.bin.appending(path: "xu2020future main highlights.md"), encoding: .utf8)
    #expect(text.hasPrefix("# Highlights of “Main text”\n"))
    #expect(text.contains("Page 1, blue\n\n> Heat kills\n> more people\n\nold\n"))
    #expect(text.contains("Page 2 of an earlier PDF, "))
    #expect(text.contains("> (a drawn area, without text)"))
    // Without highlights there is nothing to write.
    _ = try await store.addPDF(desk.pdf("More"), label: "Appendix", to: "xu2020future")
    try await store.removePDF("appendix", from: "xu2020future")
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.bin.path).count == 3)
}

@Test func aPDFStaysWhenItsHighlightsCannotBeKept() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    // It has no room for the words, but would take the PDF.
    let store = LibraryStore(root: desk.root) { file in
        if file.pathExtension == "md" { throw Full() }
        try FileManager.default.moveItem(at: file, to: desk.bin.appending(path: file.lastPathComponent))
    }
    _ = await store.load()
    let before = try desk.snapshot()
    await #expect(throws: Full.self) { try await store.removePDF("main", from: "xu2020future") }
    #expect(try desk.snapshot() == before)
}

@Test func replacingAPDFKeepsTheOldOneInTheTrash() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let old = try desk.data("xu2020future/main.pdf")
    let new = try desk.pdf("Corrected")
    var moved = try #require(await store.paper("xu2020future")).highlights[0]
    moved.page = 7
    try await store.replacePDF("main", in: "xu2020future", with: new, relocated: [moved])
    let paper = try #require(await store.paper("xu2020future"))
    #expect(try desk.data("xu2020future/main.pdf") == Data(contentsOf: new))
    #expect(paper.highlights.map(\.page) == [7, 1] && paper.thoughts == ["h1": "old"] && paper.parts.count == 1)
    let binned = try FileManager.default.contentsOfDirectory(at: desk.bin, includingPropertiesForKeys: nil)
    #expect(try binned.map { try Data(contentsOf: $0) } == [old])
}

@Test func aTrashThatFailsChangesNothing() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let store = LibraryStore(root: desk.root) { _ in throw Full() }
    var moved = try #require(await store.load().first).highlights[0]
    moved.page = 7
    let before = try desk.snapshot()
    await #expect(throws: Full.self) { try await store.remove("xu2020future") }
    await #expect(throws: Full.self) { try await store.removePDF("main", from: "xu2020future") }
    await #expect(throws: Full.self) {
        try await store.replacePDF("main", in: "xu2020future", with: desk.pdf("New"), relocated: [moved])
    }
    #expect(try desk.snapshot() == before)
    #expect(await store.paper("xu2020future")?.highlights.first?.page == 0)
}

@Test func aFolderWithoutPaperJSONShowsItsPDFs() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    try FileManager.default.copyItem(at: desk.pdf(), to: desk.file("xu2020future/appendix.pdf"))
    for damage in [
        nil, "{", #"{"version":1,"added":"2020-01-01T00:00:00Z","pdfs":[{"id":"x","file":"../../x.pdf","label":"X"}]}"#,
        #"{"version":1,"added":"2020-01-01T00:00:00Z","pdfs":[{"id":"x","file":"entry.bib","label":"X"}]}"#,
    ] {
        try FileManager.default.removeItem(at: desk.file("xu2020future/paper.json"))
        if let damage { try desk.write(damage, to: "xu2020future/paper.json") }
        let store = desk.store()
        let paper = try #require(await store.load().first)
        #expect(paper.parts.map(\.label) == ["Main text", "Appendix"])
        #expect(paper.problems.count == (damage == nil ? 0 : 1))
        if damage == nil {
            try await store.setGroups([], was: [], of: "xu2020future")
            try desk.write("", to: "xu2020future/paper.json")
        } else {
            await #expect(throws: LibraryError.self) {
                try await store.addPDF(desk.pdf("New"), label: "S1", to: "xu2020future")
            }
            #expect(try desk.text("xu2020future/paper.json") == damage)
            #expect(!desk.exists("xu2020future/s1.pdf"))
        }
    }
}

@Test func filesFromANewerCarrelAreNotWritten() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let newer = #"{"version":2,"highlights":[]}"#
    try desk.write(newer, to: "xu2020future/highlights.json")
    let store = desk.store()
    #expect(await store.load().first?.problems.first?.contains("newer") == true)
    await #expect(throws: LibraryError.self) { try await store.setHighlights([], was: [], in: "xu2020future") }
    #expect(try desk.text("xu2020future/highlights.json") == newer)
}

// MARK: Renaming

@Test func renameRefusesATakenOrUnusableKey() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    try FileManager.default.createDirectory(at: desk.file("stray"), withIntermediateDirectories: true)
    let before = try desk.snapshot()
    for taken in ["abe2019rain", "Abe2019RAIN", "stray"] {
        await #expect(throws: LibraryError.keyTaken(taken)) { try await store.rename("xu2020future", to: taken) }
    }
    for bad in ["", "a b", "../x", ".x"] {
        await #expect(throws: LibraryError.invalidKey(bad)) { try await store.rename("xu2020future", to: bad) }
    }
    await #expect(throws: LibraryError.unknownPaper("nobody")) { try await store.rename("nobody", to: "somebody") }
    #expect(try await store.rename("xu2020future", to: "xu2020future") == 0)
    #expect(try desk.snapshot() == before)
}

@Test func renameCanChangeCapitalsOnly() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.rename("xu2020future", to: "Xu2020Future")
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.root.path).contains("Xu2020Future"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.file("Xu2020Future").path).contains("Xu2020Future.md"))
    await settle()
    #expect(await store.paper("xu2020future") == nil)
    #expect(await store.paper("Xu2020Future")?.problems == [])
}

/// Stops a rename after each of its steps, as a crash would, and starts again.
@Test(arguments: 1...4) func aRenameCutShortLosesNothingAndCanBeFinished(steps: Int) async throws {
    let desk = try Desk()
    let first = try await onePaper(desk)
    _ = try await first.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    let other = "abe2019rain/abe2019rain.md"
    try desk.write(desk.text(other) + "\nSee [[xu2020future]].\n", to: other)
    let whole = try #require(await first.paper("xu2020future"))

    try desk.edit("xu2020future/entry.bib", "xu2020future", "xu2020niche")
    if steps > 1 { try desk.edit(other, "xu2020future", "xu2020niche") }
    if steps > 2 { try desk.edit("xu2020future/xu2020future.md", "xu2020future", "xu2020niche") }
    if steps > 3 {
        try FileManager.default.moveItem(
            at: desk.file("xu2020future/xu2020future.md"), to: desk.file("xu2020future/xu2020niche.md"))
    }
    let store = desk.store()
    #expect(await store.load().count == 2)
    let half = try #require(await store.paper("xu2020future"))
    #expect(half.problems.count == 1 && half.problems[0].contains("xu2020niche"))
    #expect(half.thoughts == whole.thoughts && half.highlights == whole.highlights && half.parts == whole.parts)

    _ = try await store.rename("xu2020future", to: "xu2020niche")
    let done = try #require(await store.paper("xu2020niche"))
    #expect(done.problems == [] && done.thoughts == whole.thoughts)
    #expect(try desk.text(other).contains("[[xu2020niche]]"))
    for (path, data) in try desk.snapshot() {
        #expect(!path.contains("xu2020future") && !String(decoding: data, as: UTF8.self).contains("xu2020future"))
    }
}

@Test func renameStopsBeforeItStartsWhenANoteCannotBeChanged() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    let bad = Data([0xE9, 0x20]) + Data("[[xu2020future]]".utf8)
    try bad.write(to: desk.file("abe2019rain/abe2019rain.md"))
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.self) { try await store.rename("xu2020future", to: "xu2020niche") }
    #expect(try desk.snapshot() == before)
    // One that does not name the paper is in nobody's way.
    try Data([0xE9, 0x20]).write(to: desk.file("abe2019rain/abe2019rain.md"))
    _ = try await store.rename("xu2020future", to: "xu2020niche")
    #expect(try desk.data("abe2019rain/abe2019rain.md") == Data([0xE9, 0x20]))
}

// MARK: Several references in one entry.bib

private let otherEntry = "@book{parent2001,\n  title = {{Parent}},\n}\n\n"

/// The states a rename to `xu2020niche` passes through, its paper second in the file.
@Test(arguments: 1...4, [false, true])
func aRenameCutShortAmongSeveralReferencesCanBeFinished(steps: Int, hasOtherNote: Bool) async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    try desk.write(otherEntry + desk.text("xu2020future/entry.bib"), to: "xu2020future/entry.bib")
    if hasOtherNote {
        let words = "> q ([p. 1](carrel://parent2001/main/z1)) ^z1\n\nabout the parent\n"
        try desk.write(words, to: "xu2020future/parent2001.md")
    }
    try desk.edit("xu2020future/entry.bib", "xu2020future", "xu2020niche")
    if steps > 2 { try desk.edit("xu2020future/xu2020future.md", "xu2020future", "xu2020niche") }
    if steps > 3 {
        try FileManager.default.moveItem(
            at: desk.file("xu2020future/xu2020future.md"), to: desk.file("xu2020future/xu2020niche.md"))
    }
    let store = desk.store()
    let half = try #require(await store.load().first)
    #expect(half.thoughts == ["h1": "old"] && half.reference.title != "Parent")
    #expect(half.problems.contains { $0.contains("xu2020niche") } && !half.problems.contains { $0.contains("to parent2001") })

    _ = try await store.rename("xu2020future", to: "xu2020niche")
    let done = try #require(await store.paper("xu2020niche"))
    #expect(done.thoughts == ["h1": "old"] && done.reference.title == "Future niche")
    #expect(try desk.text("xu2020niche/entry.bib").hasPrefix(otherEntry))
    #expect(desk.exists("xu2020niche/xu2020niche.md") && !desk.exists("xu2020niche/xu2020future.md"))
}

@Test func renameRefusesTheKeyOfAnotherReferenceInTheFile() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    for (own, note) in [("xu2020future", "xu2020future"), ("mine2020", "mine2020")] {
        // The second time the folder's key is not in the file, and the note says which one is.
        try desk.write(
            otherEntry + "@article{\(own),\n  title = {{Future niche}},\n}\n", to: "xu2020future/entry.bib")
        if note != "xu2020future" { try desk.edit("xu2020future/xu2020future.md", "\"@xu2020future\"", "\"@\(note)\"") }
        let store = desk.store()
        #expect(await store.load().first?.reference.title == "Future niche")
        let before = try desk.snapshot()
        for taken in ["parent2001", "Parent2001"] {
            await #expect(throws: LibraryError.keyTaken(taken)) { try await store.rename("xu2020future", to: taken) }
        }
        #expect(try desk.snapshot() == before)
    }
}

@Test func anUnclearReferenceIsNotGuessed() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    try desk.write(otherEntry + "@article{second2002,\n  title = {{Second}},\n}\n", to: "xu2020future/entry.bib")
    let before = try desk.snapshot()
    let store = desk.store()
    let paper = try #require(await store.load().first)
    #expect(paper.reference.title.isEmpty && paper.thoughts == ["h1": "old"] && paper.problems.count == 1)
    #expect(paper.problems.first?.contains("parent2001, second2002") == true)
    await #expect(throws: LibraryError.self) { try await store.rename("xu2020future", to: "xu2020niche") }
    #expect(try desk.snapshot() == before)
}

@Test func renameBringsTheNoteInStepWithTheEntry() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try await store.setGroups(["Aim 2"], was: [], of: "xu2020future")
    try desk.edit("xu2020future/entry.bib", "Future niche", "Corrected title")
    try desk.edit("xu2020future/entry.bib", "2020-05-04", "2021-05-04")
    _ = try await store.rename("xu2020future", to: "xu2021niche")
    let note = try desk.text("xu2021niche/xu2021niche.md")
    #expect(note.contains(#"title: "Corrected title""#) && note.contains("year: 2021"))
    #expect(note.contains(#"citekey: "@xu2021niche""#) && note.contains("- Aim 2"))
}

@Test func renameAddsNoYAMLToANoteWithoutIt() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try desk.write("Just words on [[xu2020future]].\n", to: "xu2020future/xu2020future.md")
    #expect(try await store.rename("xu2020future", to: "xu2020niche") == 1)
    #expect(try desk.text("xu2020niche/xu2020niche.md") == "Just words on [[xu2020niche]].\n")
}

@Test func renameChangesNothingWhenItsOwnNoteCannotBeWritten() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try Data([0xE9, 0x20]).write(to: desk.file("xu2020future/xu2020future.md"))
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.self) { try await store.rename("xu2020future", to: "xu2020niche") }
    #expect(try desk.snapshot() == before)
}

// MARK: Steps that fail

private func lock(_ file: URL, _ isLocked: Bool = true) throws {
    try FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o444 : 0o644], ofItemAtPath: file.path)
}

@Test(arguments: ["highlights.json", "paper.json"])
func aPDFStaysWhenAFileThatTellsOfItIsLocked(name: String) async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try lock(desk.file("xu2020future/\(name)"))
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.notWritable(name)) { try await store.removePDF("main", from: "xu2020future") }
    #expect(try desk.snapshot() == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.bin.path).isEmpty)
}

/// A file that locks up after the PDF went to the Trash, with and without a paper.json at the start.
@Test(arguments: ["highlights.json", "paper.json"], [false, true])
func aRemovalCutShortCanBeFinished(name: String, hasManifest: Bool) async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    if !hasManifest { try FileManager.default.removeItem(at: desk.file("xu2020future/paper.json")) }
    let (bin, locked) = (desk.bin, desk.file("xu2020future/\(name)"))
    let store = LibraryStore(root: desk.root) { file in
        // The Trash gives a second file of the same name another one.
        let isTaken = FileManager.default.fileExists(atPath: bin.appending(path: file.lastPathComponent).path)
        try FileManager.default.moveItem(at: file, to: bin.appending(path: (isTaken ? "2 " : "") + file.lastPathComponent))
        if file.pathExtension == "pdf" { try lock(locked) }
    }
    _ = await store.load()
    await #expect(throws: LibraryError.notWritable(name)) { try await store.removePDF("main", from: "xu2020future") }
    let half = try #require(await store.paper("xu2020future"))
    #expect(half.parts.map(\.id) == ["main"] && half.problems.contains { $0.contains("main.pdf is missing") })
    try lock(locked, false)
    try await store.removePDF("main", from: "xu2020future")
    let done = try #require(await store.paper("xu2020future"))
    #expect(done.parts.isEmpty && done.highlights.isEmpty && done.problems.isEmpty)
}

@Test func undoingAReplacementSparesAFileFromElsewhere() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let (main, theirs) = (desk.file("xu2020future/main.pdf"), Data("from another program".utf8))
    let old = try Data(contentsOf: main)
    let store = LibraryStore(root: desk.root) { _ in
        try theirs.write(to: main, options: .atomic)
        throw Full()
    }
    var moved = try #require(await store.load().first).highlights[0]
    moved.page = 7
    let kept = "main (replaced).pdf"
    await #expect(throws: LibraryError.changedOutside(file: "main.pdf", kept: kept)) {
        try await store.replacePDF("main", in: "xu2020future", with: desk.pdf("New"), relocated: [moved])
    }
    #expect(try Data(contentsOf: main) == theirs)
    #expect(try desk.data("xu2020future/\(kept)") == old)
    #expect(await store.paper("xu2020future")?.highlights.first?.page == 0)
}

@Test func onlyTheAppsOwnCopyIsDiscarded() throws {
    let desk = try Desk()
    try desk.write("ours", to: "a.pdf")
    let ours = try #require(PaperRecord.outside(of: desk.file("a.pdf")))
    try desk.write("theirs", to: "a.pdf")
    #expect(!LibraryStore.discard(desk.file("a.pdf"), ifStill: ours))
    #expect(try desk.text("a.pdf") == "theirs")
    let now = try #require(PaperRecord.outside(of: desk.file("a.pdf")))
    #expect(LibraryStore.discard(desk.file("a.pdf"), ifStill: now))
    #expect(try desk.snapshot().isEmpty)
}

// MARK: Changes made from an old list

@Test(arguments: [false, true]) func onlyTheDifferenceIsApplied(isLoaded: Bool) async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let (a, b, c, d) = (highlight("a"), highlight("b"), highlight("c"), highlight("d"))
    var (theirB, theirD, mineB, mineC) = (b, d, b, c)
    theirB.colour = 3
    theirD.colour = 3
    mineB.colour = 4
    mineC.colour = 4
    // Outside: b and d changed, c removed, x added. The store may have seen it or not.
    try PaperFiles.encode([a, theirB, theirD, highlight("x")]).write(to: desk.file("xu2020future/highlights.json"))
    let store = desk.store()
    if isLoaded { _ = await store.load() }
    // Here: a removed, b and c changed, n added.
    try await store.setHighlights([mineB, mineC, d, highlight("n")], was: [a, b, c, d], in: "xu2020future")
    let stored = try PaperFiles.highlights(from: desk.data("xu2020future/highlights.json"))
    #expect(Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0.colour) }) == ["b": 4, "c": 4, "d": 3, "x": 2, "n": 2])
}

@Test func highlightsKeepTheCallersOrder() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let was = try #require(await store.paper("xu2020future")).highlights
    try await store.setHighlights([was[1]], was: was, in: "xu2020future")
    try await store.setHighlights(was, was: [was[1]], in: "xu2020future")
    #expect(await store.paper("xu2020future")?.highlights == was)
}

@Test func groupsTheStoreHasNotSeenStay() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    try desk.edit("xu2020future/xu2020future.md", "groups: []", "groups:\n  - Theirs")
    let store = desk.store()
    try await store.setGroups(["Mine"], was: [], of: "xu2020future")
    #expect(await store.paper("xu2020future")?.groups == ["Theirs", "Mine"])
}

@Test(arguments: ["highlights.json", "paper.json"]) func aPaperWithoutItsEntryIsStillThere(kept: String) async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    try FileManager.default.removeItem(at: desk.file("xu2020future/entry.bib"))
    for name in ["highlights.json", "paper.json"] where name != kept {
        try FileManager.default.removeItem(at: desk.file("xu2020future/\(name)"))
    }
    let store = desk.store()
    let paper = try #require(await store.load().first)
    #expect(paper.id == "xu2020future" && paper.thoughts == ["h1": "old"] && paper.parts.count == 1)
    #expect(paper.problems.count == 1 && paper.problems.first?.contains("entry.bib") == true)
    #expect(try await eventually { try desk.text("library.bib").contains("% Left out") })
    #expect(!desk.exists("xu2020future/entry.bib"))
}

// MARK: Folders coming and going

@Test func papersComeAndGoFromOutside() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let away = desk.folder.appending(path: "away")
    try FileManager.default.moveItem(at: desk.file("xu2020future"), to: away)
    #expect(await eventually { await store.paper("xu2020future") == nil })
    try FileManager.default.moveItem(at: away, to: desk.file("xu2020future"))
    #expect(await eventually { await store.paper("xu2020future")?.thoughts["h1"] == "old" })
}

@Test func aLibraryThatCannotBeReachedKeepsItsPapers() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let away = desk.folder.appending(path: "away")
    try FileManager.default.moveItem(at: desk.root, to: away)
    #expect(await store.load().count == 1)
    #expect(await !store.problems.isEmpty)
    await #expect(throws: LibraryError.self) { try await store.add(reference("b2020"), pdf: nil) }
    #expect(!FileManager.default.fileExists(atPath: desk.root.path))
}

// MARK: The generators

@Test func sampleLibraryLoadsAsMade() async throws {
    let desk = try Desk()
    try SampleLibrary.make(papers: 12, highlightsEach: 11, in: desk.root)
    let papers = await desk.store().load()
    #expect(papers == (0..<12).reversed().map { SampleLibrary.paper($0, highlights: 11) })
}

@Test func samplePDFsAreWhatTheySay() throws {
    let two = try #require(
        PDFDocument(
            data: SamplePDF.make(pages: 2, columns: 2) { page in
                (0..<200).map { "p\(page)w\($0)" }.joined(separator: "\n")
            }))
    #expect(two.pageCount == 2 && two.page(at: 1)?.string?.contains("p1w0") == true)
    let page = try #require(two.page(at: 0))
    let words = try #require(page.string) as NSString
    let left = try #require(page.selection(for: words.range(of: "p0w0")))
    let right = try #require(page.selection(for: words.range(of: "p0w70")))
    #expect(left.bounds(for: page).maxX < right.bounds(for: page).minX)
    #expect(try PDFDocument(data: SamplePDF.withoutText())?.page(at: 0)?.string?.isEmpty != false)
    let locked = try #require(PDFDocument(data: SamplePDF.locked(password: "pw")))
    #expect(locked.isLocked && locked.unlock(withPassword: "pw"))
    #expect(try PDFDocument(data: SamplePDF.truncated())?.page(at: 0)?.string != "Page 1")
}

// MARK: Nothing but a paper, and only the right file

@Test func onlyAPaperCanBeRemoved() async throws {
    let desk = try Desk()
    let first = try await onePaper(desk)
    try FileManager.default.createDirectory(at: desk.file("drafts"), withIntermediateDirectories: true)
    try desk.write("mine", to: "drafts/notes.txt")
    try desk.write("mine", to: "todo.md")
    let before = try desk.snapshot()
    for store in [first, desk.store()] {
        for name in ["library.bib", "drafts", "todo.md", "nobody", "XU2020future", "", ".", "..", "xu2020future/main.pdf"] {
            await #expect(throws: LibraryError.unknownPaper(name)) { try await store.remove(name) }
        }
    }
    #expect(try desk.snapshot() == before && desk.exists("library.bib"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.bin.path).isEmpty)
    // A store that has not read the library yet reads it first.
    try await desk.store().remove("xu2020future")
    #expect(!desk.exists("xu2020future"))
}

/// Two files on a disk that tells capitals apart; on this one, two names for the same file.
@Test func partsThatDifferOnlyByCapitalsAreNotMixedUp() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let isOneFile = desk.exists("xu2020future/MAIN.pdf")
    if !isOneFile { try FileManager.default.copyItem(at: desk.pdf("Other"), to: desk.file("xu2020future/Main.pdf")) }
    try desk.edit(
        "xu2020future/paper.json", #""pdfs" : ["#,
        #""pdfs" : [{"file" : "Main.pdf", "id" : "other", "label" : "Other"},"#)
    let store = desk.store()
    #expect(await store.load().first?.parts.map(\.id) == ["other", "main"])
    let pdf = try desk.data("xu2020future/main.pdf")
    if isOneFile {
        await #expect(throws: LibraryError.self) {
            try await store.replacePDF("other", in: "xu2020future", with: desk.pdf("New"), relocated: [])
        }
        #expect(try desk.data("xu2020future/main.pdf") == pdf)
    }
    try await store.removePDF("other", from: "xu2020future")
    #expect(try desk.data("xu2020future/main.pdf") == pdf)
    let paper = try #require(await store.paper("xu2020future"))
    #expect(paper.parts.map(\.id) == ["main"] && paper.highlights.count == 2 && paper.problems == [])
    // The last one to name the file takes it along.
    try await store.removePDF("main", from: "xu2020future")
    #expect(!desk.exists("xu2020future/main.pdf"))
}

@Test func aNewPDFNeverSharesANameButForCapitals() async throws {
    let desk = try Desk()
    let store = desk.store()
    _ = try await store.add(reference(), pdf: nil)
    try desk.write("theirs", to: "xu2020future/Appendix.PDF")
    let part = try await store.addPDF(desk.pdf(), label: "Appendix", to: "xu2020future")
    #expect(part.file == "appendix-2.pdf" && part.id == "appendix-2")
    #expect(try desk.text("xu2020future/Appendix.PDF") == "theirs")
}

// MARK: Accents in keys

@Test(arguments: [true, false]) func renameChangesLinksInBothAccentForms(isComposed: Bool) async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let (composed, decomposed) = ("jos\u{e9}2020rain", "jose\u{301}2020rain")
    let key = isComposed ? composed : decomposed
    let folder = desk.file(key)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try desk.write("@article{\(key),\n  title = {{Rain}},\n}\n", to: "\(key)/entry.bib")
    try desk.write("About [[\(composed)]] and @\(decomposed).\n", to: "\(key)/\(key).md")
    let other = "xu2020future/xu2020future.md"
    let encoded = ["jos%C3%A92020rain", "jose%CC%812020rain"].map { "[x](carrel://\($0)/main/h1)" }.joined()
    try desk.write(
        "[[\(composed)]] [[\(decomposed)|x]] @\(composed) @\(decomposed) \(encoded) [[jose2020rain]] @\(composed)s\n", to: other)
    let count = try await store.rename(key, to: "jose2021rain")
    #expect(count == 8)
    let link = "[x](carrel://jose2021rain/main/h1)"
    let expected = "[[jose2021rain]] [[jose2021rain|x]] @jose2021rain @jose2021rain \(link)\(link) [[jose2020rain]] @\(composed)s\n"
    #expect(try desk.data(other) == Data(expected.utf8))
    #expect(try desk.text("jose2021rain/jose2021rain.md") == "About [[jose2021rain]] and @jose2021rain.\n")
}

// MARK: What is left lying about

@Test func aPaperInAFolderThatCannotBeAKeyIsNamed() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try FileManager.default.createDirectory(at: desk.file("my drafts"), withIntermediateDirectories: true)
    try desk.write("mine", to: "my drafts/a.txt")
    #expect(await store.problems == [])
    await settle()
    let changes = Changes(store)
    await settle()
    changes.forget()
    try FileManager.default.copyItem(at: desk.file("xu2020future"), to: desk.file("xu2020future 2"))
    #expect(await eventually { await store.problems.count == 1 })
    #expect(await store.problems.first?.contains("“xu2020future 2”") == true)
    #expect(await eventually { !changes.all.isEmpty }, "a reader hears that there is something new to show")
    let fresh = desk.store()
    #expect(await fresh.load().count == 1)
    #expect(await fresh.problems.count == 1)
    try FileManager.default.moveItem(at: desk.file("xu2020future 2"), to: desk.folder.appending(path: "away"))
    #expect(await eventually { await store.problems.isEmpty })
}

@Test(arguments: [true, false]) func aLeftoverOfAReplacementIsNamed(hasManifest: Bool) async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    if !hasManifest { try FileManager.default.removeItem(at: desk.file("xu2020future/paper.json")) }
    for name in ["main (replaced).pdf", "main (replaced 2).pdf"] {
        try FileManager.default.copyItem(at: desk.pdf(), to: desk.file("xu2020future/\(name)"))
    }
    #expect(await eventually { await store.paper("xu2020future")?.problems.count == 2 })
    let paper = try #require(await store.paper("xu2020future"))
    #expect(paper.problems.contains { $0.contains("“main (replaced).pdf”") && $0.contains("main.pdf") })
    #expect(paper.parts.map(\.file) == ["main.pdf"])
    // Once it is gone, so is the word of it.
    for name in ["main (replaced).pdf", "main (replaced 2).pdf"] {
        try FileManager.default.removeItem(at: desk.file("xu2020future/\(name)"))
    }
    #expect(await eventually { await store.paper("xu2020future")?.problems == [] })
}

// MARK: Renames and replacements cut short

/// No thought tells the paper's own note from the one on the other reference.
@Test(arguments: [false, true]) func aRenameWithoutThoughtsAmongSeveralReferencesCanBeFinished(isOtherDamaged: Bool) async throws {
    let desk = try Desk()
    let first = desk.store()
    _ = try await first.add(reference(), pdf: nil)
    try desk.write(otherEntry + desk.text("xu2020future/entry.bib"), to: "xu2020future/entry.bib")
    let about = isOtherDamaged ? Data([0xE9, 0x20]) : Data("About the parent.\n".utf8)
    try about.write(to: desk.file("xu2020future/parent2001.md"))
    try desk.edit("xu2020future/entry.bib", "xu2020future", "xu2020niche")
    try desk.edit("xu2020future/xu2020future.md", "xu2020future", "xu2020niche")
    try desk.write(desk.text("xu2020future/xu2020future.md") + "\nFree words\n", to: "xu2020future/xu2020future.md")
    try FileManager.default.moveItem(
        at: desk.file("xu2020future/xu2020future.md"), to: desk.file("xu2020future/xu2020niche.md"))

    let store = desk.store()
    _ = try await store.rename("xu2020future", to: "xu2020niche")
    let done = try #require(await store.paper("xu2020niche"))
    #expect(done.reference.title == "Future niche" && !desk.exists("xu2020future"))
    #expect(try desk.text("xu2020niche/xu2020niche.md").contains("Free words"))
    #expect(try desk.data("xu2020niche/parent2001.md") == about)
}

/// The folder locks up while the old PDF is on its way to the Trash. Nobody put a file there.
@Test func aFolderThatBecameReadOnlyIsNotAnotherProgramsFile() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    let folder = desk.file("xu2020future")
    let old = try desk.data("xu2020future/main.pdf")
    let store = LibraryStore(root: desk.root) { _ in
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        throw Full()
    }
    _ = await store.load()
    let new = try desk.pdf("New")
    let kept = "main (replaced).pdf"
    await #expect(throws: LibraryError.notPutBack(file: "main.pdf", kept: kept)) {
        try await store.replacePDF("main", in: "xu2020future", with: new, relocated: [])
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    #expect(try desk.data("xu2020future/main.pdf") == Data(contentsOf: new))
    #expect(try desk.data("xu2020future/\(kept)") == old)
}

// MARK: Labels, link counts, marks and origins

@Test func renamingAPDFChangesItsLabelOnly() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let part = try await store.addPDF(desk.pdf("More"), label: "Appendix", to: "xu2020future")
    let before = try desk.snapshot()
    try await store.renamePDF("appendix", to: " Supplement 1\n", in: "xu2020future")
    let paper = try #require(await store.paper("xu2020future"))
    #expect(paper.parts.map(\.label) == ["Main text", "Supplement 1"] && paper.parts.last?.file == part.file)
    var after = try desk.snapshot()
    #expect(try PaperFiles.manifest(from: #require(after["xu2020future/paper.json"])).pdfs == paper.parts)
    after["xu2020future/paper.json"] = before["xu2020future/paper.json"]
    #expect(after == before)
    // A blank label would leave nothing to click on.
    try await store.renamePDF("appendix", to: "  ", in: "xu2020future")
    #expect(await store.paper("xu2020future")?.parts.last?.label == "Supplement 1")
    await #expect(throws: LibraryError.unknownPart("nope")) {
        try await store.renamePDF("nope", to: "x", in: "xu2020future")
    }
    try desk.write("{", to: "xu2020future/paper.json")
    await #expect(throws: LibraryError.self) { try await store.renamePDF("main", to: "x", in: "xu2020future") }
    #expect(try desk.text("xu2020future/paper.json") == "{")
}

@Test func linksAreCountedAsTheRenameChangesThem() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    let other = "abe2019rain/abe2019rain.md"
    // Before the watcher can tell of it.
    try desk.write(desk.text(other) + "\n[[xu2020future]] @xu2020future, @xu2020futures\n", to: other)
    let before = try desk.snapshot()
    let count = try await store.linkCount(renaming: "xu2020future", to: "xu2020niche")
    #expect(count == 4)
    #expect(try await store.linkCount(renaming: "xu2020future", to: "xu2020future") == 0)
    #expect(try await store.linkCount(renaming: "abe2019rain", to: "abe2019wind") == 1)
    #expect(try desk.snapshot() == before)
    // It says no where the rename would.
    await #expect(throws: LibraryError.keyTaken("abe2019rain")) {
        try await store.linkCount(renaming: "xu2020future", to: "abe2019rain")
    }
    await #expect(throws: LibraryError.invalidKey("a b")) {
        try await store.linkCount(renaming: "xu2020future", to: "a b")
    }
    try lock(desk.file(other))
    await #expect(throws: LibraryError.notWritable("abe2019rain.md")) {
        try await store.linkCount(renaming: "xu2020future", to: "xu2020niche")
    }
    try lock(desk.file(other), false)
    #expect(try desk.snapshot() == before)
    #expect(try await store.rename("xu2020future", to: "xu2020niche") == count)
}

@Test func aHighlightNotFoundInTheNewPDFIsMarked() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    #expect(try !desk.text("xu2020future/highlights.json").contains("notFound"))
    var lost = try #require(await store.paper("xu2020future")).highlights[0]
    lost.notFound = true
    try await store.replacePDF("main", in: "xu2020future", with: desk.pdf("Corrected"), relocated: [lost])
    let paper = try #require(await desk.store().load().first)
    #expect(paper.highlights.map(\.notFound) == [true, nil] && paper.thoughts == ["h1": "old"] && paper.problems == [])
    // Found again in the next file, it is as if it had never been marked.
    lost.notFound = nil
    try FileManager.default.removeItem(at: desk.bin.appending(path: "main (replaced).pdf"))
    try await store.replacePDF("main", in: "xu2020future", with: desk.pdf("Corrected again"), relocated: [lost])
    #expect(try !desk.text("xu2020future/highlights.json").contains("notFound"))
}

@Test func whereAPaperCameFromIsKept() async throws {
    let desk = try Desk()
    let store = desk.store()
    _ = try await store.add(reference(), pdf: desk.pdf(), source: "doi")
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    #expect(try !desk.text("abe2019rain/paper.json").contains("source"))
    _ = try await store.addPDF(desk.pdf("More"), label: "Appendix", to: "xu2020future")
    try await store.renamePDF("appendix", to: "S1", in: "xu2020future")
    try await store.removePDF("appendix", from: "xu2020future")
    #expect(try desk.text("xu2020future/paper.json").contains(#""source" : "doi""#))
}

@Test func groupsFollowOnlyTheCallersDifference() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try await store.setGroups(["Aim 1", "Aim 2"], was: [], of: "xu2020future")
    // Added outside, and seen by the store but not by a form that was already open.
    try desk.edit("xu2020future/xu2020future.md", "  - Aim 2", "  - Aim 2\n  - Theirs")
    #expect(await eventually { await store.paper("xu2020future")?.groups.count == 3 })
    try await store.setGroups(["Aim 2", "Mine"], was: ["Aim 1", "Aim 2"], of: "xu2020future")
    #expect(await store.paper("xu2020future")?.groups == ["Aim 2", "Theirs", "Mine"])
}

@Test func fieldsTheAppDoesNotKnowAreKept() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let marks = "xu2020future/highlights.json"
    try desk.edit(marks, #"{"version":1,"#, #"{"version":1,"by":{"n":[1,2.5,null,true,"a/b"]},"#)
    try desk.edit(marks, #""id":"h1""#, #""id":"h1","origin":"ABC""#)
    try desk.edit("xu2020future/paper.json", #""version" : 1"#, #""version" : 1, "found" : [{"doi" : "10.1000/x"}]"#)
    try desk.edit("xu2020future/paper.json", #""id" : "main""#, #""id" : "main", "pages" : 12"#)
    var now = try #require(await store.paper("xu2020future")).highlights
    let was = now
    now[0].colour = 5
    now.removeLast()
    try await store.setHighlights(now, was: was, in: "xu2020future")
    try await store.renamePDF("main", to: "Paper", in: "xu2020future")
    let text = try desk.text(marks)
    #expect(text.contains(#""by":{"n":[1,2.5,null,true,"a/b"]}"#) && text.contains(#""origin":"ABC""#))
    #expect(text.contains(#""colour":5"#) && !text.contains("h2") && text.split(separator: "\n").count == 3)
    let manifest = try JSONValue(desk.data("xu2020future/paper.json"))
    #expect(manifest["found"] == .array([.object(["doi": .string("10.1000/x")])]))
    #expect(
        manifest["pdfs"]
            == .array([
                .object([
                    "file": .string("main.pdf"), "id": .string("main"), "label": .string("Paper"), "pages": .int(12),
                ])
            ]))
    #expect(await store.paper("xu2020future")?.problems == [])
}

/// Written back changed or not at all, such a number would be lost.
@Test(arguments: [
    "1e999", "-1e400", "1.5e-9223372036854775808", "1e9223372036854775807", "1.5e-99999999999999999999", "0.5E-700",
    "123456789012345678901234567890123456789012345678901", "0.12345678901234567890123456789012345678901234567",
])
func aNumberThatWouldChangeStopsTheSave(number: String) async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try desk.edit("xu2020future/highlights.json", #""id":"h1""#, #""id":"h1","other":\#(number)"#)
    try desk.edit("xu2020future/paper.json", #""version" : 1"#, #""version" : 1, "other" : [\#(number)]"#)
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.self) {
        try await store.setHighlights([highlight("h3")], was: [], in: "xu2020future")
    }
    await #expect(throws: LibraryError.self) { try await store.renamePDF("main", to: "x", in: "xu2020future") }
    #expect(try desk.snapshot() == before)
}

/// Found out before the PDF is on its way to the Trash.
@Test func aFileThatCannotBeKeptStopsTheChangeOfAPDF() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try desk.edit("xu2020future/highlights.json", #""id":"h1""#, #""id":"h1","other":1e999"#)
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.self) { try await store.removePDF("main", from: "xu2020future") }
    await #expect(throws: LibraryError.self) {
        try await store.replacePDF("main", in: "xu2020future", with: desk.pdf("New"), relocated: [])
    }
    #expect(try desk.snapshot() == before)
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.bin.path).isEmpty)
}

@Test(arguments: [
    "12345678901234567890123456789", "0.1", "-2.50e3", "1E-7", "9007199254740993", "-0.0", "1e300", "0.12345678901234567890",
    "99999999999999999999999999999999999999", "2.5e-120", "4896203428349240.4978", "776219387040385510669391009378e-14",
])
func aNumberComesBackAsItWas(number: String) async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try desk.edit("xu2020future/highlights.json", #""id":"h1""#, #""id":"h1","other":\#(number),"text2":"at 1e999""#)
    try await store.setHighlights([highlight("h3")], was: [], in: "xu2020future")
    let text = try desk.text("xu2020future/highlights.json")
    let written = try #require(text.firstMatch(of: /"other":([^,}]+)/)?.1)
    #expect(Decimal(string: String(written)) == Decimal(string: number) && text.contains("h3"))
}

/// Both names are one file on most Macs, though lower case does not make them the same.
@Test func partsWithNamesTheDiskTakesForOneAreNotMixedUp() async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    try FileManager.default.copyItem(at: desk.pdf("Street"), to: desk.file("xu2020future/straße.pdf"))
    guard desk.exists("xu2020future/strasse.pdf") else { return }
    try desk.edit(
        "xu2020future/paper.json", #""pdfs" : ["#,
        #""pdfs" : [{"file" : "straße.pdf", "id" : "a", "label" : "A"},{"file" : "strasse.pdf", "id" : "b", "label" : "B"},"#)
    let store = desk.store()
    try await store.removePDF("a", from: "xu2020future")
    #expect(desk.exists("xu2020future/strasse.pdf"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.bin.path).isEmpty)
}

/// The paper never had a note, and the one in its folder is on the other reference.
@Test func aRenameOfAPaperWithoutANoteCanBeFinished() async throws {
    let desk = try Desk()
    _ = try await desk.store().add(reference(), pdf: nil)
    try desk.write(otherEntry + desk.text("xu2020future/entry.bib"), to: "xu2020future/entry.bib")
    try desk.edit("xu2020future/entry.bib", "xu2020future", "xu2020niche")
    try FileManager.default.removeItem(at: desk.file("xu2020future/xu2020future.md"))
    try desk.write("About the parent.\n", to: "xu2020future/parent2001.md")
    let store = desk.store()
    _ = try await store.rename("xu2020future", to: "xu2020niche")
    #expect(await store.paper("xu2020niche")?.reference.title == "Future niche")
    #expect(try desk.text("xu2020niche/parent2001.md") == "About the parent.\n" && !desk.exists("xu2020niche/xu2020niche.md"))
}

/// A disk that is taken out can leave an empty folder where the library was.
@Test func anEmptyFolderInPlaceOfTheLibraryGetsNoBibliography() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    #expect(await eventually { desk.exists("library.bib") })
    try FileManager.default.moveItem(at: desk.root, to: desk.folder.appending(path: "disk"))
    try FileManager.default.createDirectory(at: desk.root, withIntermediateDirectories: true)
    #expect(await eventually { await store.paper("xu2020future") == nil })
    try await Task.sleep(for: .milliseconds(800))
    #expect(!desk.exists("library.bib"))
}

@Test func theBibliographyOfALibraryFollowsItsLastPaper() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    #expect(await eventually { (try? desk.text("library.bib").contains("xu2020future")) == true })
    try await store.remove("xu2020future")
    #expect(await eventually { (try? desk.text("library.bib").contains("xu2020future")) == false })
    #expect(desk.exists("library.bib"))
}

/// Zotero's folder can be anywhere, and is known by its database.
@Test func anyFolderOfZoteroIsKnown() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")
    defer { removeFolder(folder) }
    let own = folder.appending(path: "Work/Zotero"), usual = folder.appending(path: "Usual")
    try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
    #expect(!Zotero.holds(own.appending(path: "Papers"), zotero: usual) && Zotero.holds(usual.appending(path: "Papers"), zotero: usual))
    try Data().write(to: own.appending(path: "zotero.sqlite"))
    #expect(Zotero.holds(own, zotero: usual) && Zotero.holds(own.appending(path: "storage/not there/yet"), zotero: usual))
    #expect(!Zotero.holds(folder.appending(path: "Work"), zotero: usual))
}
