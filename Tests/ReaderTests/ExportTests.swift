import AppKit
import CryptoKit
import Foundation
import Kit
import Library
import PDFKit
import Support
import Testing

@testable import Reader

private func sum(_ file: URL) throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: file)) }

private func mark(_ id: String, page: Int = 0, colour: Int = 1, rects: [Rect] = [Rect(x: 60, y: 700, w: 300, h: 12)]) -> Highlight {
    Highlight(
        id: id, part: "main", page: page, rects: rects, start: 0, length: 9, colour: colour, text: "some text",
        created: Date(timeIntervalSinceReferenceDate: 800_000_000))
}

private func marks(on page: PDFPage?) -> [PDFAnnotation] { page?.annotations.filter { $0.type == "Highlight" } ?? [] }

private func hex(_ colour: NSColor?) -> Int {
    guard let colour = colour?.usingColorSpace(.sRGB) else { return -1 }
    return [colour.redComponent, colour.greenComponent, colour.blueComponent].reduce(0) { $0 << 8 | Int(($1 * 255).rounded()) }
}

/// Where the lines of an annotation are on the page.
private func lines(of annotation: PDFAnnotation) -> [CGRect] {
    let points = (annotation.quadrilateralPoints ?? []).map(\.pointValue)
    return stride(from: 0, to: points.count - 3, by: 4).map { first in
        points[first..<first + 4].reduce(CGRect.null) { box, point in
            box.union(CGRect(x: point.x + annotation.bounds.minX, y: point.y + annotation.bounds.minY, width: 0, height: 0))
        }
    }
}

@Suite struct ExportTests {
    @Test func theCopyHasTheHighlights() throws {
        let folder = try TemporaryFolder()
        let (original, copy) = (folder.file("main.pdf"), folder.file("copy.pdf"))
        try SamplePDF.make(pages: 3) { "Page \($0) has some words." }.write(to: original)
        let before = try sum(original)
        let document = try #require(PDFDocument(url: original))
        let two = [Rect(x: 60, y: 700, w: 300, h: 12), Rect(x: 60, y: 680, w: 120, h: 12)]
        let all = (1...6).map { mark("h\($0)", page: $0 == 6 ? 2 : 0, colour: $0, rects: two) }
        try exportCopy(of: document, highlights: all, thoughts: ["h2": "Räume für [[xu2020]]\nzweite Zeile"], to: copy)

        #expect(try sum(original) == before)
        #expect((0..<3).allSatisfy { document.page(at: $0)?.annotations.isEmpty == true })
        let read = try #require(PDFDocument(url: copy))
        #expect(read.pageCount == 3 && read.page(at: 1)?.string?.contains("Page 1") == true)
        let first = marks(on: read.page(at: 0))
        try #require(first.count == 5)
        #expect(first.map { hex($0.color) } == [0xFFD400, 0x5FB236, 0x2EA8E5, 0xE56EEE, 0xA28AE5])
        #expect(marks(on: read.page(at: 1)).isEmpty)
        #expect(marks(on: read.page(at: 2)).map { hex($0.color) } == [0xFF6666])
        #expect(first.map { $0.contents ?? "" } == ["", "Räume für [[xu2020]]\nzweite Zeile", "", "", ""])
        #expect(first[0].shouldPrint)
        // The name of the Mac's user, which PDFKit puts in by itself.
        #expect(first.allSatisfy { ($0.userName ?? "").isEmpty })
        #expect(lines(of: first[0]).count == 2)
        for (line, rect) in zip(lines(of: first[0]), two) {
            #expect(rect.frame.insetBy(dx: -0.1, dy: -0.1).contains(line) && line.width > rect.w - 3 && line.height > rect.h - 3)
        }
    }

    @Test func turnedAndCutPagesKeepTheirPlaces() throws {
        let folder = try TemporaryFolder()
        let data = try SamplePDF.turned(SamplePDF.make { _ in "Some words." }, by: 90, crop: CGRect(x: 40, y: 300, width: 500, height: 500))
        let document = try #require(PDFDocument(data: data))
        try exportCopy(of: document, highlights: [mark("a")], thoughts: [:], to: folder.file("copy.pdf"))
        // Held on to, since a page does not keep its document.
        let read = try #require(PDFDocument(url: folder.file("copy.pdf")))
        let page = try #require(read.page(at: 0))
        #expect(page.rotation == 90 && page.bounds(for: .cropBox) == CGRect(x: 40, y: 300, width: 500, height: 500))
        let line = try #require(marks(on: page).first.map(lines)?.first)
        #expect(CGRect(x: 59, y: 699, width: 302, height: 14).contains(line))
    }

    /// Links and the marks of other programs stay.
    @Test func whatWasInTheFileStays() throws {
        let folder = try TemporaryFolder()
        let document = try #require(PDFDocument(data: SamplePDF.make(pages: 2) { "Page \($0)" }))
        let link = PDFAnnotation(bounds: CGRect(x: 60, y: 600, width: 50, height: 20), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.org/a")
        document.page(at: 0)?.addAnnotation(link)
        let root = PDFOutline(), section = PDFOutline()
        section.label = "Methods"
        section.destination = document.page(at: 1).map { PDFDestination(page: $0, at: CGPoint(x: 0, y: 500)) }
        root.insertChild(section, at: 0)
        document.outlineRoot = root
        try exportCopy(of: document, highlights: [mark("a")], thoughts: [:], to: folder.file("copy.pdf"))
        let read = try #require(PDFDocument(url: folder.file("copy.pdf")))
        #expect(read.page(at: 0)?.annotations.compactMap(\.url).map(\.absoluteString) == ["https://example.org/a"])
        #expect(read.outlineRoot?.child(at: 0)?.label == "Methods")
        #expect(document.page(at: 0)?.annotations.count == 1)
    }

    /// One that is not in this file has a place that means nothing.
    @Test func whatHasNoPlaceIsLeftOut() throws {
        let folder = try TemporaryFolder()
        let document = try #require(PDFDocument(data: SamplePDF.make { _ in "Words" }))
        var lost = mark("lost")
        lost.notFound = true
        let all = [lost, mark("far", page: 9), mark("empty", rects: []), mark("a")]
        try exportCopy(of: document, highlights: all, thoughts: ["lost": "x"], to: folder.file("copy.pdf"))
        let read = try #require(PDFDocument(url: folder.file("copy.pdf")))
        #expect(marks(on: read.page(at: 0)).count == 1)
    }

    @Test func theOriginalCannotBeReplaced() throws {
        let folder = try TemporaryFolder()
        let original = folder.file("main.pdf")
        try SamplePDF.make { _ in "Words" }.write(to: original)
        try FileManager.default.createSymbolicLink(at: folder.file("link.pdf"), withDestinationURL: original)
        let before = try sum(original)
        let document = try #require(PDFDocument(url: original))
        for name in ["main.pdf", "MAIN.pdf", "link.pdf"] {
            #expect(throws: ExportProblem.isOriginal) {
                try exportCopy(of: document, highlights: [mark("a")], thoughts: [:], to: folder.file(name))
            }
        }
        #expect(try sum(original) == before)
        #expect(folder.names == ["link.pdf", "main.pdf"])
    }

    @Test func aFailedWriteLeavesNothing() throws {
        let folder = try TemporaryFolder()
        let document = try #require(PDFDocument(data: SamplePDF.make { _ in "Words" }))
        func export(to file: URL) throws { try exportCopy(of: document, highlights: [mark("a")], thoughts: [:], to: file) }
        // A folder has the name.
        let taken = folder.file("taken.pdf")
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: taken.appending(path: "inside"))
        #expect(throws: ExportProblem.self) { try export(to: taken) }
        #expect(folder.names == ["taken.pdf"])
        #expect(throws: ExportProblem.self) { try export(to: folder.file("no such folder/copy.pdf")) }

        // An older copy stays as it is when the new one cannot be written, and is replaced when it can.
        let copy = folder.file("copy.pdf")
        try Data("older".utf8).write(to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.url.path)
        #expect(throws: ExportProblem.self) { try export(to: copy) }
        #expect(try Data(contentsOf: copy) == Data("older".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.url.path)
        #expect(folder.names == ["copy.pdf", "taken.pdf"])
        try export(to: copy)
        #expect(PDFDocument(url: copy)?.pageCount == 1)
        #expect(folder.names == ["copy.pdf", "taken.pdf"])
    }

    @Test func aFileWithOnlyAnOwnersPasswordCanBeExported() throws {
        let folder = try TemporaryFolder()
        let document = try #require(PDFDocument(data: SamplePDF.make(password: "") { _ in "Words" }))
        try exportCopy(of: document, highlights: [mark("a")], thoughts: [:], to: folder.file("copy.pdf"))
        let read = try #require(PDFDocument(url: folder.file("copy.pdf")))
        #expect(!read.isLocked && marks(on: read.page(at: 0)).count == 1 && read.page(at: 0)?.string?.contains("Words") == true)
    }

    @Test func exportKeepsOutOfTheLibraryAndZotero() throws {
        let folder = try TemporaryFolder()
        let zotero = folder.file("Zotero"), library = folder.file("Papers")
        for place in [zotero, library] { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: library.appending(path: "other.pdf"))
        func problem(_ file: URL) -> ExportProblem? { ExportProblem.with(file, library: library, zotero: zotero) }
        #expect(problem(zotero.appending(path: "copy.pdf")) == .inZotero)
        #expect(problem(library.appending(path: "other.pdf")) == .inLibrary)
        #expect(problem(library.appending(path: "copy.pdf")) == nil)
        #expect(problem(folder.file("Zotero copies.pdf")) == nil)
    }
}

// MARK: The command

extension ReaderControllerTests {
    @Test func exportCommandAsksAndTells() async throws {
        let desk = try await Desk(appendix: ["More words"])
        let folder = try TemporaryFolder()
        try desk.click("towns")
        desk.press("ve3")
        #expect(await desk.saved { $0.highlights.count == 1 })
        let id = try #require(desk.work.currentHighlight)
        _ = try await desk.work.store.setThought("Use this.", for: id, in: Desk.key, was: nil)
        #expect(await desk.saved { $0.thoughts[id] == "Use this." })
        let before = try sum(desk.file)

        var asked: [String] = []
        desk.reader.askWhere = { name, _ in
            asked.append(name)
            return folder.file(name)
        }
        desk.work.run("export-pdf")
        #expect(await desk.eventually { desk.reader.shownHint?.contains("with highlights.pdf") == true })
        #expect(asked == ["\(Desk.key) with highlights.pdf"])
        let read = try #require(PDFDocument(url: folder.file("\(Desk.key) with highlights.pdf")))
        // Once, although the page on show has it too.
        #expect(marks(on: read.page(at: 0)).map(\.contents) == ["Use this."])
        #expect(marks(on: read.page(at: 0)).map { hex($0.color) } == [0x2EA8E5])
        #expect(try sum(desk.file) == before)
        #expect(desk.work.notice == nil)

        // The appendix has a name of its own, so that it does not take the place of the first.
        desk.work.current?.part = try #require(try desk.paper.parts.last?.id)
        #expect(await desk.eventually { desk.pdf.map { $0.file != desk.file } ?? false })
        desk.work.run("export-pdf")
        #expect(await desk.eventually { asked.count == 2 })
        #expect(asked.last == "\(Desk.key) Appendix with highlights.pdf")
    }

    /// Long files take half a minute.
    @Test func exportShowsThatItIsUnderWay() async throws {
        let desk = try await Desk(appendix: ["More words"])
        let folder = try TemporaryFolder()
        var asked = 0
        desk.reader.askWhere = { _, _ in
            asked += 1
            return folder.file("copy \(asked).pdf")
        }
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        Exports.of(desk.work).beforeExporting = { for await _ in gate { break } }
        desk.work.run("export-pdf")
        #expect(await desk.eventually { desk.reader.shownHint == "Exporting…" })
        // Another remark takes its place for a moment only.
        desk.reader.hint.show("Something else", for: .milliseconds(30))
        #expect(await desk.eventually { desk.reader.shownHint == "Exporting…" })
        // Not twice at a time.
        desk.work.run("export-pdf")
        try await Task.sleep(for: .milliseconds(50))
        #expect(asked == 1 && desk.reader.shownHint == "Exporting…")
        #expect(folder.names.isEmpty)

        // It is about this PDF, and there again when the user comes back to it.
        desk.work.current?.part = try #require(try desk.paper.parts.last?.id)
        #expect(await desk.eventually { desk.pdf.map { $0.file != desk.file } ?? false })
        #expect(desk.reader.shownHint == nil)
        desk.work.current?.part = "main"
        #expect(await desk.eventually { desk.pdf?.file == desk.file })
        #expect(desk.reader.shownHint == "Exporting…")

        open.yield()
        #expect(await desk.eventually { desk.reader.shownHint?.hasPrefix("Saved as") == true })
        #expect(folder.names == ["copy 1.pdf"])
        // After a failure it can be tried again too.
        Exports.of(desk.work).beforeExporting = {}
        desk.reader.askWhere = { _, _ in folder.file("no such folder/copy.pdf") }
        desk.work.run("export-pdf")
        #expect(await desk.eventually { desk.work.notice != nil })
        #expect(desk.reader.shownHint != "Exporting…" && Exports.of(desk.work).files.isEmpty)
    }

    @Test func exportSaysWhyNot() async throws {
        let desk = try await Desk()
        var place: URL?
        var asked = 0
        desk.reader.askWhere = { _, _ in
            asked += 1
            return place
        }
        // The user thought better of it.
        desk.work.run("export-pdf")
        #expect(await desk.eventually { asked == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.work.notice == nil && desk.reader.shownHint == nil)

        // No PDF of the library may be replaced, this one or another.
        let before = try sum(desk.file)
        place = desk.file
        desk.work.run("export-pdf")
        #expect(await desk.eventually { desk.work.notice != nil })
        #expect(desk.work.notice?.hasPrefix("The copy was not saved.") == true)
        #expect(try sum(desk.file) == before)

        desk.work.notice = nil
        place = desk.root.appending(path: "no such folder/copy.pdf")
        desk.work.run("export-pdf")
        #expect(await desk.eventually { desk.work.notice != nil })
    }
}
