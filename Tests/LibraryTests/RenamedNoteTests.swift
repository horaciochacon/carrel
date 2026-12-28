import Foundation
import Support
import Testing

@testable import Library

/// A note that the user, or a sync tool, gave another name must not look as if it were empty, and
/// a second one must not begin beside it.

private let key = "xu2020future"
private let note = "xu2020future/xu2020future.md"

private func move(_ desk: Desk, _ old: String, _ new: String) throws {
    try FileManager.default.moveItem(at: desk.file(old), to: desk.file(new))
}

@Test func aRenamedNoteIsNamedAndNoSecondOneBegins() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try desk.edit(note, "\n## Highlights", "\nFree words\n\n## Highlights")
    try move(desk, note, "\(key)/My notes.md")
    #expect(await eventually { await store.paper(key)?.problems.contains { $0.contains("“My notes.md”") } == true })
    let paper = try #require(await store.paper(key))
    #expect(paper.note == .elsewhere(["My notes.md"]) && paper.thoughts == ["h1": "old"])
    // Nothing the user writes goes into a second note.
    for write in [
        { _ = try await store.setThought("new", for: "h2", in: key, was: nil) },
        { try await store.setGroups(["a"], was: [], of: key) },
        { _ = try await store.rename(key, to: "xu2020niche") },
    ] as [() async throws -> Void] {
        await #expect(throws: LibraryError.self) { try await write() }
    }
    #expect(!desk.exists(note) && !desk.exists("xu2020niche"))
    #expect(await store.url(of: .note, in: key)?.lastPathComponent == "My notes.md")
    // One step puts it right.
    try await store.takeNoteBack(in: key)
    #expect(try desk.text(note).contains("Free words") && !desk.exists("\(key)/My notes.md"))
    #expect(await store.paper(key)?.note == .there)
    #expect(await store.paper(key)?.problems.isEmpty == true)
    #expect(try await store.setThought("new", for: "h2", in: key, was: nil) == .saved)
}

/// Also when it happened while Carrel was not running, and with a note that holds no thoughts.
@Test(arguments: [true, false]) func aNoteRenamedBeforeTheStartIsFound(hasThought: Bool) async throws {
    let desk = try Desk()
    let first = try await onePaper(desk)
    if !hasThought { _ = try await first.setThought(nil, for: "h1", in: key, was: "old") }
    try move(desk, note, "\(key)/Other.md")
    try desk.write("Nothing about it.\n", to: "\(key)/shopping.md")
    let store = desk.store()
    let paper = try #require(await store.load().first)
    #expect(paper.note == .elsewhere(["Other.md"]) && paper.thoughts == (hasThought ? ["h1": "old"] : [:]))
    // What is changed in it now shows.
    if hasThought {
        try desk.edit("\(key)/Other.md", "old", "newer")
        #expect(await eventually { await store.paper(key)?.thoughts == ["h1": "newer"] })
    }
}

/// It goes away for good, or its words do.
@Test(arguments: [true, false]) func aNoteRenamedBeforeTheStartIsMissedToo(isRemoved: Bool) async throws {
    let desk = try Desk()
    _ = try await onePaper(desk)
    try move(desk, note, "\(key)/Other.md")
    let store = desk.store()
    #expect(await store.load().first?.note == .elsewhere(["Other.md"]))
    if isRemoved {
        try FileManager.default.moveItem(at: desk.file("\(key)/Other.md"), to: desk.bin.appending(path: "note.md"))
        #expect(await eventually { await store.paper(key)?.note == .away })
    } else {
        try desk.write("Something else.\n", to: "\(key)/Other.md")
    }
    #expect(await eventually { await store.paper(key)?.note == .missing })
    let paper = try #require(await store.paper(key))
    #expect(paper.thoughts == ["h1": "old"] && paper.problems.contains { $0.contains("xu2020future.md") })
    await #expect(throws: LibraryError.self) { try await store.setThought("new", for: "h2", in: key, was: nil) }
    #expect(!desk.exists(note))
}

/// Editors take this file away for a moment too, also after it has been read again.
@Test(arguments: [true, false]) func aRenamedNoteThatIsAwayForAMomentIsNoAlarm(beforeStart: Bool) async throws {
    let desk = try Desk()
    var store = try await onePaper(desk)
    let other = "\(key)/Other.md", aside = desk.folder.appending(path: "aside.md")
    try move(desk, note, other)
    if beforeStart {
        store = desk.store()
        _ = await store.load()
    }
    #expect(await eventually { await store.paper(key)?.note == .elsewhere(["Other.md"]) })
    try desk.edit(other, "old", "newer")
    #expect(await eventually { await store.paper(key)?.thoughts == ["h1": "newer"] })
    try FileManager.default.moveItem(at: desk.file(other), to: aside)
    #expect(await eventually { await store.paper(key)?.note != .elsewhere(["Other.md"]) })
    let paper = try #require(await store.paper(key))
    #expect(paper.note == .away && paper.problems.isEmpty && paper.thoughts == ["h1": "newer"])
    try FileManager.default.moveItem(at: aside, to: desk.file(other))
    #expect(await eventually { await store.paper(key)?.note == .elsewhere(["Other.md"]) })
}

@Test func aFileThatExistsIsNeverOverwrittenByTheOldName() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try move(desk, note, "\(key)/Other.md")
    #expect(await eventually { await store.paper(key)?.note == .elsewhere(["Other.md"]) })
    try desk.write("Mine\n", to: note)
    try? await store.takeNoteBack(in: key)
    #expect(try desk.text(note) == "Mine\n" && desk.exists("\(key)/Other.md"))
}

@Test func severalNotesOnOnePaperAreAllNamed() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try FileManager.default.copyItem(at: desk.file(note), to: desk.file("\(key)/A.md"))
    await settle()
    #expect(await store.paper(key)?.problems.isEmpty == true, "a copy beside the note is the user's own affair")
    try move(desk, note, "\(key)/B.md")
    #expect(await eventually { await store.paper(key)?.note == .elsewhere(["A.md", "B.md"]) })
    let problem = await store.paper(key)?.problems.first ?? ""
    #expect(problem.contains("A.md") && problem.contains("B.md") && problem.contains("xu2020future.md"))
    await #expect(throws: LibraryError.self) { try await store.takeNoteBack(in: key) }
    await #expect(throws: LibraryError.self) { try await store.setThought("new", for: "h2", in: key, was: nil) }
}

/// Editors save by renaming, and a sync tool takes a file away before it puts the new one there.
@Test func aNoteThatIsAwayForAMomentIsNoAlarm() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let aside = desk.folder.appending(path: "aside.md")
    try FileManager.default.moveItem(at: desk.file(note), to: aside)
    #expect(await eventually { await store.paper(key)?.note == .away })
    let paper = try #require(await store.paper(key))
    #expect(paper.problems.isEmpty && paper.thoughts == ["h1": "old"])
    await #expect(throws: LibraryError.self) { try await store.setThought("new", for: "h2", in: key, was: nil) }
    #expect(!desk.exists(note))
    try FileManager.default.moveItem(at: aside, to: desk.file(note))
    #expect(await eventually { await store.paper(key)?.note == .there })
    #expect(await store.paper(key)?.thoughts == ["h1": "old"])
}

/// Its thoughts stay in sight, and the user says when a new note may begin.
@Test func aNoteThatIsGoneIsSaidToBe() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    try await store.setGroups(["heat"], was: [], of: key)
    try FileManager.default.moveItem(at: desk.file(note), to: desk.bin.appending(path: "note.md"))
    #expect(await eventually { await store.paper(key)?.note == .missing })
    let paper = try #require(await store.paper(key))
    #expect(paper.problems.contains { $0.contains("xu2020future.md") } && paper.thoughts == ["h1": "old"])
    await #expect(throws: LibraryError.self) { try await store.setThought("new", for: "h2", in: key, was: nil) }
    try await store.startNote(in: key)
    let now = try #require(await store.paper(key))
    #expect(now.note == .there && now.thoughts == ["h1": "old"] && now.groups == ["heat"] && now.problems.isEmpty)
    #expect(try await store.setThought("new", for: "h2", in: key, was: nil) == .saved)
}

/// The words are in the other paper's note, which has lost its name.
@Test func linksInARenamedNoteAreNotLeftBehind() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.add(reference("abe2019rain", title: "Rain"), pdf: nil)
    try desk.edit("abe2019rain/abe2019rain.md", "---\n\n", "---\n\nSee [[xu2020future]].\n")
    try move(desk, "abe2019rain/abe2019rain.md", "abe2019rain/Rain.md")
    #expect(await eventually { await store.paper("abe2019rain")?.note == .elsewhere(["Rain.md"]) })
    await #expect(throws: LibraryError.self) { try await store.rename(key, to: "xu2020niche") }
    #expect(desk.exists(note))
}
