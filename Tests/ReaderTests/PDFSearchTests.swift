import Foundation
import PDFKit
import Support
import Testing

@testable import Reader

private func all(_ stream: AsyncStream<PageMatches>) async -> [PageMatches] {
    var found: [PageMatches] = []
    for await match in stream { found.append(match) }
    return found
}

private func ranges(of query: String, in text: String) -> [Range<Int>] {
    FoldedText(text).ranges(of: FoldedText.query(query))
}

/// What the matches say in the original text.
private func found(_ query: String, in text: String) -> [String] {
    ranges(of: query, in: text).map { (text as NSString).substring(with: NSRange($0)) }
}

// MARK: Matching

@Test func searchIgnoresCaseAccentsAndTypesetting() {
    #expect(found("resume", in: "A Résumé, a RESUME, a re\u{301}sume\u{301}") == ["Résumé", "RESUME", "re\u{301}sume\u{301}"])
    #expect(found("RÉSUMÉ", in: "a resume") == ["resume"])
    #expect(found("field office", in: "the ﬁeld oﬃce") == ["ﬁeld oﬃce"])
    #expect(found("it's", in: "It’s") == ["It’s"])
    // An accent set as a letter of its own, as older papers have it.
    #expect(found("naive", in: "na¨ıve") == ["na¨ıve"])
}

@Test func matchesPointAtTheOriginalText() {
    // Each letter before the word changes length when folded.
    let text = "ﬃ ß 𝑥 e\u{301} İ target"
    #expect(ranges(of: "target", in: text) == [text.utf16.count - 6..<text.utf16.count])
    #expect(found("ss", in: text) == ["ß"])
    #expect(found("f", in: "ﬃ") == ["ﬃ"])
    #expect(found("aa", in: "aaaa") == ["aa", "aa"])
}

@Test func searchMatchesAcrossLines() {
    #expect(found("population growth", in: "of population\ngrowth") == ["population\ngrowth"])
    #expect(found("population  growth ", in: "of population \n growth") == ["population \n growth"])
    #expect(found("population", in: "of popu-\nlation") == ["popu-\nlation"])
    #expect(found("population", in: "of popu\u{AD}\nlation") == ["popu\u{AD}\nlation"])
    #expect(found("low-income", in: "of low-\nincome") == ["low-\nincome"])
    #expect(found("low- and", in: "of low-\nand") == ["low-\nand"])
    #expect(found("low-income population", in: "low-\nincome popu-\nlation") == ["low-\nincome popu-\nlation"])
    #expect(found("lation", in: "popu-\nlation") == ["lation"])
    #expect(found("popu", in: "popu-\nlation") == ["popu"])
    #expect(found("a b", in: "ab a-b") == [])
}

@Test func emptyQueriesFindNothing() async throws {
    let search = PDFSearch(data: try SamplePDF.make { _ in "some words" })
    for query in ["", "  \n\t", "\u{AD}", "\u{301}"] {
        #expect(await all(search.matches(query, from: 0)).isEmpty)
    }
}

// MARK: Streaming

@Test func searchStreamsFromTheCurrentPage() async throws {
    let line = "Many words that say nothing at all about the thing. "
    let data = try SamplePDF.make(pages: 340) { page in
        "needle \(page)\n" + String(repeating: line, count: 60) + (page == 200 ? "\nneedle" : "")
    }
    let search = PDFSearch(data: data)
    let clock = ContinuousClock()
    let start = clock.now
    var first: Duration?
    var found: [PageMatches] = []
    for await match in await search.matches("NEEDLE", from: 200) {
        if first == nil { first = clock.now - start }
        found.append(match)
    }
    #expect(try #require(first) < .milliseconds(isOnSharedMac ? 2_000 : 100))
    #expect(found.map(\.page) == Array(200..<340) + Array(0..<200))
    #expect(found.first?.ranges.count == 2)
    #expect(found.first?.ranges.first == 0..<6)
    // The text is kept, and gives the same again.
    #expect(await all(search.matches("needle", from: 200)) == found)
}

@Test func aNewQueryDoesNotWait() async throws {
    let words = String(repeating: "Many words that say nothing at all. ", count: 80)
    let search = PDFSearch(data: try SamplePDF.make(pages: 340) { "page\($0)x \(words)" })
    // Nobody reads this one, and it goes on.
    let earlier = await search.matches("nowhere to be found", from: 0)
    var later = await search.matches("page339x", from: 339).makeAsyncIterator()
    #expect(await later.next()?.page == 339)
    #expect(await search.pagesRead < 100)
    withExtendedLifetime(earlier) {}
}

@Test func searchOffersTheWordsOfTheDocument() async throws {
    let texts = ["age-\nadjusted", "age-adjusted here", "popu-\nlation", "population"]
    let search = PDFSearch(data: try SamplePDF.make(pages: 4) { texts[$0] })
    #expect(await search.words.count("population") == 0)
    #expect(await search.readWords(from: 1, atMost: 1).count("age-adjusted") == 1)
    #expect(await search.pagesRead == 1)
    let words = await search.readWords(from: 0)
    #expect(await search.pagesRead == 4)
    #expect(words.count("population") == 1)
    #expect(words.count("age-adjusted") == 1)
    #expect(words.count("lation") == 0)
    // Pages are not counted again.
    #expect(await search.readWords(from: 0).count("population") == 1)
    #expect(pageText(texts[0]).quote(0..<13, words: words) == "age-adjusted")
    #expect(pageText(texts[2]).quote(0..<12, words: words) == "population")
}

@Test func readingWordsDoesNotHoldUpAQuery() async throws {
    let words = String(repeating: "Many words that say nothing at all. ", count: 80)
    let search = PDFSearch(data: try SamplePDF.make(pages: 340) { "page\($0)x \(words)" })
    let reading = Task { await search.readWords(from: 0) }
    var matches = await search.matches("page339x", from: 339).makeAsyncIterator()
    #expect(await matches.next()?.page == 339)
    #expect(await search.pagesRead < 100)
    reading.cancel()
    _ = await reading.value
    #expect(await search.pagesRead < 340)
}

@Test func cancellingStopsTheWork() async throws {
    let words = String(repeating: "Many words that say nothing at all. ", count: 80)
    let search = PDFSearch(data: try SamplePDF.make(pages: 340) { _ in words })
    for await _ in await search.matches("words", from: 0) { break }
    let reader = Task { for await _ in await search.matches("words", from: 100) {} }
    try await Task.sleep(for: .milliseconds(5))
    reader.cancel()
    await reader.value
    // A page that was being read may still finish.
    try await Task.sleep(for: .milliseconds(50))
    let read = await search.pagesRead
    #expect(read < 340)
    try await Task.sleep(for: .milliseconds(100))
    #expect(await search.pagesRead == read)
}

@Test func searchingWhatCannotBeReadFindsNothing() async throws {
    let empty = PDFSearch(data: Data())
    #expect(await all(empty.matches("a", from: 0)).isEmpty)
    let locked = PDFSearch(data: try SamplePDF.locked(password: "pw"))
    #expect(await all(locked.matches("password", from: 0)).isEmpty)
    let one = PDFSearch(data: try SamplePDF.make { _ in "words" })
    #expect(await all(one.matches("words", from: 99)) == [PageMatches(page: 0, ranges: [0..<5])])
    #expect(await all(one.matches("words", from: -1)) == [PageMatches(page: 0, ranges: [0..<5])])
}

// MARK: Opening

@Test func badFiles() throws {
    let folder = try TemporaryFolder()
    #expect(throws: PDFProblem.locked) { try openPDF(folder.file(SamplePDF.locked(password: "pw"))) }
    #expect(throws: PDFProblem.damaged) { try openPDF(folder.file(SamplePDF.truncated())) }
    #expect(throws: PDFProblem.damaged) { try openPDF(folder.file(Data("just words".utf8))) }
    #expect(throws: PDFProblem.damaged) { try openPDF(folder.file(Data())) }
    #expect(throws: PDFProblem.damaged) { try openPDF(folder.url) }
    #expect(throws: PDFProblem.missing) { try openPDF(folder.file("none.pdf")) }

    let closed = try folder.file(SamplePDF.make { _ in "words" }, name: "closed.pdf")
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
    #expect(throws: PDFProblem.damaged) { try openPDF(closed) }

    let scan = try openPDF(folder.file(SamplePDF.withoutText()))
    #expect(PageText(page: try #require(scan.page(at: 0))).lines.isEmpty)
}

@Test func anEmptyPasswordIsNotALock() throws {
    let folder = try TemporaryFolder()
    let document = try openPDF(folder.file(SamplePDF.make(password: "") { _ in "open words" }))
    #expect(document.isEncrypted)
    #expect(PageText(page: try #require(document.page(at: 0))).quote(0..<10) == "open words")
}

/// Another program may write into the file while it is open here.
@Test func anOpenPDFStaysAsItWasRead() throws {
    let folder = try TemporaryFolder()
    let made = try SamplePDF.make(pages: 3) { "Page \($0 + 1) says this." }
    let file = try folder.file(made)
    let (document, data) = try readPDF(file)
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: 0)
    try handle.write(contentsOf: Data("rubbish".utf8))
    try handle.close()
    #expect(data == made)
    #expect(document.page(at: 2)?.string?.contains("Page 3 says this.") == true)
}

@Test func aSnapshotIsReadFromTheDiskAndLeavesNothingBehind() throws {
    let folder = try TemporaryFolder(), places = try TemporaryFolder()
    let made = try SamplePDF.make { _ in "words" }
    let file = try folder.file(made)
    #expect(snapshot(of: file, in: places.url) == made)
    #expect(places.names.isEmpty)
    let link = folder.file("link.pdf")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    #expect(snapshot(of: link, in: places.url) == made)
    #expect(chflags(file.path, UInt32(UF_IMMUTABLE)) == 0)
    defer { chflags(file.path, 0) }
    #expect(snapshot(of: file, in: places.url) == made)
    #expect(places.names.isEmpty)
    // Then the file is read as a whole instead.
    #expect(snapshot(of: file, in: places.file("none")) == nil)
    #expect(snapshot(of: folder.file("none.pdf"), in: places.url) == nil)
    #expect(places.names.isEmpty)
}
