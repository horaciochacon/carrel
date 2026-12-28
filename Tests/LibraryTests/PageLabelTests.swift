import Foundation
import Testing

@testable import Library

/// A replaced PDF moves highlights to other pages, and the note's links say so.

private let key = "xu2020future"
private let note = "xu2020future/xu2020future.md"

/// h1 on page 1 and h2 on page 2, both with a thought.
private func desk() async throws -> (Desk, LibraryStore) {
    let desk = try Desk()
    let store = try await onePaper(desk)
    _ = try await store.setThought("on p. 2", for: "h2", in: key, was: nil)
    return (desk, store)
}

/// - Parameter pages: by id, counted from 0.
private func moved(_ store: LibraryStore, _ pages: [String: Int], lost: Set<String> = []) async throws -> [Highlight] {
    try #require(await store.paper(key)).highlights.filter { pages[$0.id] != nil }.map { highlight in
        var highlight = highlight
        highlight.page = pages[highlight.id] ?? 0
        if lost.contains(highlight.id) { highlight.notFound = true }
        return highlight
    }
}

@Test func replacingAPDFBringsThePagesInTheNoteUpToDate() async throws {
    let (desk, store) = try await desk()
    let before = try desk.text(note)
    // Written outside a moment ago.
    try desk.edit(note, "\n## Highlights", "\nSee p. 1 and [p. 1](carrel://\(key)/main/h1) here.\n\n## Highlights")
    try await store.replacePDF("main", in: key, with: desk.pdf("New"), relocated: moved(store, ["h1": 4, "h2": 6]))
    let after = try desk.text(note)
    #expect(after.contains("a passage ([p. 5](carrel://\(key)/main/h1)) ^h1") && after.contains("([p. 7](carrel://\(key)/main/h2)) ^h2"))
    #expect(after.contains("See p. 1 and [p. 1](carrel://\(key)/main/h1) here.") && after.contains("\non p. 2"))
    #expect(before.count + "See p. 1 and [p. 1](carrel://\(key)/main/h1) here.\n\n".count == after.count, "nothing else changed")
}

@Test func onlyTheAppsOwnLabelChanges() async throws {
    let (desk, store) = try await desk()
    _ = try await store.addPDF(desk.pdf("More"), label: "Appendix B", to: key)
    let was = try #require(await store.paper(key)).highlights
    var extra = was[0]
    (extra.id, extra.part, extra.page) = ("a1", "appendix-b", 2)
    try await store.setHighlights(was + [extra], was: was, in: key)
    _ = try await store.setThought("x", for: "a1", in: key, was: nil)
    // Reworded by the user, and wrapped by their editor.
    try desk.edit(note, "([p. 1](carrel://\(key)/main/h1))", "([p. 1, second column](carrel://\(key)/main/h1))")
    try desk.edit(note, "[Appendix B, p. 3]", "[Appendix\n> B, p. 3]")
    try await store.replacePDF("main", in: key, with: desk.pdf("New"), relocated: moved(store, ["h1": 4, "h2": 8], lost: ["h2"]))
    try await store.replacePDF("appendix-b", in: key, with: desk.pdf("Newer"), relocated: moved(store, ["a1": 10]))
    let after = try desk.text(note)
    #expect(after.contains("[p. 1, second column]") && after.contains("[Appendix\n> B, p. 11]"))
    #expect(after.contains("([p. 2](carrel://\(key)/main/h2))"), "one that was not found has no new page")
}

@Test func aReplacementThatFailsLeavesTheNoteAsItWas() async throws {
    let (desk, _) = try await desk()
    // One label says already what the other will say.
    try desk.edit(note, "[p. 2](", "[p. 7](")
    let store = LibraryStore(root: desk.root) { _ in throw Full() }
    _ = await store.load()
    let before = try desk.snapshot()
    await #expect(throws: Full.self) {
        try await store.replacePDF("main", in: key, with: desk.pdf("New"), relocated: moved(store, ["h1": 4, "h2": 6]))
    }
    #expect(try desk.text(note) == String(decoding: before[note] ?? Data(), as: UTF8.self))
    #expect(await store.paper(key)?.highlights.map(\.page) == [0, 1])
}

@Test func aNoteThatCannotBeWrittenStopsTheReplacementFirst() async throws {
    let (desk, store) = try await desk()
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: desk.file(note).path)
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.notWritable("xu2020future.md")) {
        try await store.replacePDF("main", in: key, with: desk.pdf("New"), relocated: moved(store, ["h1": 4]))
    }
    #expect(try desk.snapshot() == before)
    // Without a new page the note has no part in it.
    try await store.replacePDF("main", in: key, with: desk.pdf("New"), relocated: moved(store, ["h1": 0]))
}
