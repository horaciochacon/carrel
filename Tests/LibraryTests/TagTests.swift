import Foundation
import Testing

@testable import Library

private let key = "xu2020niche"
private let note = "\(key)/\(key).md"

@Test func tagsAreFieldsOfTheNote() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk)
    try desk.edit(note, "groups: []", "groups: []\nmine: 3 # keep\nstatus: to read # soon")
    try await store.setTags(
        [
            TagChange(name: "use", was: [], now: ["methods", "introduction"]), TagChange(name: "topic", was: [], now: ["population: old"]),
            TagChange(name: "status", was: ["to read"], now: ["read"], isSingle: true),
        ], of: key)
    #expect(
        try desk.text(note).contains(
            """
            groups: []
            use:
              - methods
              - introduction
            topic:
              - "population: old"
            mine: 3 # keep
            status: read # soon
            """))
    let now = await store.paper(key)
    #expect(
        now?.properties == [
            "use": .list(["methods", "introduction"]), "topic": .list(["population: old"]), "status": .text("read"), "mine": .text("3"),
        ])

    // What came from outside meanwhile stays.
    try desk.edit(note, "  - introduction", "  - introduction\n  - theirs")
    try await store.setTags([TagChange(name: "use", was: ["methods", "introduction"], now: ["methods"])], of: key)
    #expect(await store.paper(key)?.properties["use"] == .list(["methods", "theirs"]))
    try await store.setTags(
        [TagChange(name: "use", was: ["methods", "theirs"], now: []), TagChange(name: "status", was: ["read"], now: [], isSingle: true)],
        of: key)
    let text = try desk.text(note)
    #expect(text.contains("use: []") && text.contains("status: # soon\n") && text.contains("mine: 3 # keep"))
}

@Test func commentsStayBesideASingleTag() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk)
    try desk.edit(note, "groups: []", "groups: []\nstatus: read # mine\nstage:\n  # first\n  - a\n  # second\n  - b")
    try await store.setTags(
        [
            TagChange(name: "status", was: ["read"], now: [], isSingle: true),
            TagChange(name: "stage", was: ["a", "b"], now: ["b"], isSingle: true),
        ], of: key)
    #expect(try desk.text(note).contains("status: # mine\nstage:\n  # second\n  - b\n  # first\n"))
    #expect(await store.paper(key)?.properties == ["stage": .list(["b"])])
    try await store.setTags([TagChange(name: "status", was: [], now: ["to read"], isSingle: true)], of: key)
    #expect(try desk.text(note).contains("status: to read # mine\n"))
}

@Test func aFieldWithSomethingElseIsLeftAlone() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk)
    try desk.edit(note, "groups: []", "groups: []\nuse:\n  a: 1")
    let before = try desk.text(note)
    for name in ["use", "title"] {
        await #expect(throws: LibraryError.self) {
            try await store.setTags([TagChange(name: "topic", was: [], now: ["x"]), TagChange(name: name, was: [], now: ["x"])], of: key)
        }
    }
    #expect(try desk.text(note) == before)
}

@Test func aNewNoteKeepsTheTags() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk)
    try await store.setTags(
        [TagChange(name: "use", was: [], now: ["methods"]), TagChange(name: "status", was: [], now: ["read"], isSingle: true)], of: key)
    var note = NoteFile(text: try desk.text("\(key)/\(key).md"))
    let fields = note.properties
    note = NoteFile.new(for: Reference(type: "misc", key: key, fields: [:]), groups: [])
    for (name, property) in fields { note.set(property, for: name) }
    #expect(note.properties == fields && fields.count == 2)
}

@MainActor @Test func tagsAreFoundBySearch() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk)
    try await store.setTags(
        [TagChange(name: "use", was: [], now: ["methods"]), TagChange(name: "status", was: [], now: ["reading"], isSingle: true)], of: key)
    let catalogue = Catalogue(store: store)
    await catalogue.loaded()
    for (query, isFound) in [
        ("use:methods", true), ("use:meth niche", true), ("methods", true), ("use:\"methods\" status:read", true),
        ("status:\"reading\"", true),
        ("status:\"read\"", false), ("status:\"read", true), ("use:results", false), ("se:\"methods\"", false),
        ("use:\"Methods\" 2021", false),
    ] { #expect(catalogue.search(query, group: nil).isEmpty != isFound, "\(query)") }
}
