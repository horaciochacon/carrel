import Foundation
import Testing

@testable import Library

private let key = "xu2020niche"

private func word(_ desk: Desk, _ text: String) throws -> URL {
    let file = desk.folder.appending(path: "\(UUID().uuidString).docx")
    try Data(text.utf8).write(to: file)
    return file
}

@Test func aWordFileStaysBesideItsPDF() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk, pdf: desk.pdf("Main"))
    let original = try word(desk, "one")
    let part = try await store.addPDF(desk.pdf("One"), label: "Supplementary Table 1", original: original, to: key)
    #expect(
        part
            == PDFPart(
                id: "supplementary-table-1", file: "supplementary-table-1.pdf", label: "Supplementary Table 1",
                original: "supplementary-table-1.docx", originalSize: 3))
    #expect(try desk.text("\(key)/supplementary-table-1.docx") == "one")
    // Also after the app starts anew.
    let again = desk.store()
    #expect(await again.load().first?.parts.last == part)
    // The same Word file does not come twice, though its PDF is made anew.
    #expect(try await again.addPDF(desk.pdf("One, made later"), label: "Appendix", original: original, to: key) == part)
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.file(key).path).filter { $0.hasPrefix(".") } == [])

    // A PDF that went missing comes back in its place.
    try FileManager.default.removeItem(at: desk.file("\(key)/\(part.file)"))
    #expect(try await again.addPDF(desk.pdf("One, once more"), label: "Appendix", original: original, to: key) == part)
    #expect(desk.exists("\(key)/\(part.file)") && !desk.exists("\(key)/appendix.pdf"))

    try await again.removePDF(part.id, from: key)
    #expect(
        try FileManager.default.contentsOfDirectory(atPath: desk.bin.path).sorted() == [
            "supplementary-table-1.docx", "supplementary-table-1.pdf",
        ])
    #expect(await again.paper(key)?.parts.map(\.id) == ["main"])
}

/// Whatever the user has there, of either kind, keeps its name and what is in it.
/// The last is another name to anyone who compares letters, and the same one to the disk.
@Test(arguments: ["appendix.docx", "Appendix.PDF", "ſupplement.pdf"]) func aFileOfTheUsersIsNeverWrittenOver(_ name: String) async throws {
    let desk = try Desk()
    let store = try await barePaper(desk, pdf: desk.pdf("Main"))
    try desk.write("mine", to: "\(key)/\(name)")
    let part = try await store.addPDF(
        desk.pdf("One"), label: name.hasPrefix("ſ") ? "Supplement" : "Appendix", original: word(desk, "one"), to: key)
    let new = name.hasPrefix("ſ") ? "supplement-2" : "appendix-2"
    #expect(part.file == "\(new).pdf" && part.original == "\(new).docx")
    #expect(try desk.text("\(key)/\(name)") == "mine" && desk.text("\(key)/\(new).docx") == "one")
    // Entry, highlights, note, paper.json, main.pdf, the user's own and these two.
    #expect(try FileManager.default.contentsOfDirectory(atPath: desk.file(key).path).count == 8)
}

@Test func nothingIsLeftWhenThePartCannotBeWritten() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk, pdf: desk.pdf("Main"))
    let manifest = desk.file("\(key)/paper.json")
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: manifest.path)
    let before = try desk.snapshot()
    await #expect(throws: LibraryError.self) {
        try await store.addPDF(desk.pdf("One"), label: "Appendix", original: word(desk, "one"), to: key)
    }
    #expect(try desk.snapshot() == before)
    let other = desk.folder.appending(path: "notes.md")
    try Data("x".utf8).write(to: other)
    await #expect(throws: LibraryError.self) { try await store.addPDF(desk.pdf("One"), label: "Appendix", original: other, to: key) }
    #expect(try desk.snapshot() == before)
}

/// Removing a part puts its original in the Trash, so that must never be another file.
@Test(arguments: ["../../x.docx", ".hidden.docx", "entry.bib", "xu2020niche.md", "/etc/x.docx", ""]) func anOriginalIsAWordFileInTheFolder(
    _ name: String
) async throws {
    let desk = try Desk()
    _ = try await barePaper(desk, pdf: desk.pdf("Main"))
    try desk.edit("\(key)/paper.json", #""file" : "main.pdf","#, #""file" : "main.pdf", "original" : "\#(name)","#)
    let paper = try #require(await desk.store().load().first)
    #expect(paper.problems.contains { $0.contains("paper.json") }, "\(paper.problems)")
}

@Test func whatWasLookedForIsRemembered() async throws {
    let desk = try Desk()
    let store = try await barePaper(desk, pdf: desk.pdf("Main"))
    #expect(await store.paper(key)?.searched == nil)
    try await store.setSearched("10.1000/niche", of: key)
    let again = desk.store()
    #expect(await again.load().first?.searched == "10.1000/niche")
    // It stays when something else changes in the file.
    try await again.renamePDF("main", to: "Article", in: key)
    #expect(await again.paper(key)?.searched == "10.1000/niche")

    // A folder without a paper.json gets none, or PDFs put there later would not be seen.
    try FileManager.default.removeItem(at: desk.file("\(key)/paper.json"))
    try await again.setSearched("10.1000/other", of: key)
    #expect(!desk.exists("\(key)/paper.json"))
}

/// Whatever the user has taken away, or put another in place of, does not come back by itself.
@Test(arguments: [false, true]) func aChangedPDFIsNotLookedForAgain(isRemoved: Bool) async throws {
    let desk = try Desk()
    let store = desk.store()
    _ = await store.load()
    let paper = Reference(type: "article", key: key, fields: ["title": "Niche", "date": "2020", "doi": "10.1000/niche"])
    _ = try await store.add(paper, pdf: desk.pdf("Main"))
    #expect(await store.paper(key)?.searched == nil)
    if isRemoved {
        try await store.removePDF("main", from: key)
    } else {
        try await store.replacePDF("main", in: key, with: desk.pdf("Another"), relocated: [])
    }
    #expect(await store.paper(key)?.searched == "10.1000/niche")
}
