import Foundation
import Library

/// Whole libraries of made-up papers, written straight to disk. The same call always gives the
/// same words.
public enum SampleLibrary {
    /// One highlight in this many has a thought.
    private static let highlightsPerThought = 5

    private static let words = """
        climate city health river model future growth water heat urban forest income birth data mobility \
        region survey coast energy food migration trend policy season storm harvest school market
        """.split(separator: " ").map(String.init)

    /// - Parameter folder: where to make it; a new temporary folder when nil.
    /// - Returns: the library's folder.
    @discardableResult
    public static func make(papers: Int, highlightsEach: Int, in folder: URL? = nil) throws -> URL {
        let root = folder ?? FileManager.default.temporaryDirectory.appending(path: "carrel-sample-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pdf = try SamplePDF.make(pages: 3) { page in passage(page, length: 200) }
        for number in 0..<papers { try write(paper(number, highlights: highlightsEach), pdf: pdf, in: root) }
        return root
    }

    /// The keys of papers for measuring, one of each kind that may be slow in its own way.
    public struct Kinds: Sendable {
        public let small: String, scanned: String, long: String, marked: String, withAppendix: String
        public var all: [String] { [small, scanned, long, marked, withAppendix] }
        /// Ten of mixed size for the tabs, these among them.
        public let tabs: [String]
    }

    /// A library as `make` gives it with nine more papers: a scan, one of 340 pages, one with 300
    /// highlights, one with an appendix, and five of other sizes for the tabs.
    public static func makeKinds(papers: Int, highlightsEach: Int, in root: URL) throws -> Kinds {
        try make(papers: papers, highlightsEach: highlightsEach, in: root)
        func text(_ page: Int) -> String { passage(page, length: 420) }
        func add(_ number: Int, highlights: Int = 0, _ pdf: Data, appendix: Data? = nil) throws -> String {
            var paper = paper(papers + number, highlights: highlights)
            if appendix != nil { paper.parts.append(PDFPart(id: "appendix", file: "appendix.pdf", label: "Appendix")) }
            try write(paper, pdf: pdf, in: root)
            try appendix?.write(to: root.appending(path: "\(paper.id)/appendix.pdf"))
            return paper.id
        }
        let small = paper(papers - 1, highlights: 0).id
        let scanned = try add(0, SamplePDF.scanned(pages: 12, text: text))
        let long = try add(1, SamplePDF.make(pages: 340, text: text))
        let marked = try add(2, highlights: 300, SamplePDF.make(pages: 12, columns: 2, text: text))
        let withAppendix = try add(3, SamplePDF.make(pages: 10, text: text), appendix: SamplePDF.make(pages: 40, columns: 2, text: text))
        let others = [
            try add(4, highlights: 20, SamplePDF.make(pages: 120, text: text)),
            try add(5, SamplePDF.scanned(pages: 30, text: text)),
            try add(6, highlights: 20, SamplePDF.make(pages: 25, columns: 2, text: text)),
            try add(7, highlights: 20, SamplePDF.make(pages: 60, columns: 2, text: text)),
            try add(8, SamplePDF.make(pages: 15, text: text)),
        ]
        // The large ones apart, so that a neighbour is now a small one and now a large one.
        let tabs = [small, others[0], scanned, others[4], long, marked, others[1], withAppendix, others[2], others[3]]
        return Kinds(small: small, scanned: scanned, long: long, marked: marked, withAppendix: withAppendix, tabs: tabs)
    }

    /// The paper as a store will load it.
    public static func paper(_ number: Int, highlights count: Int) -> Paper {
        let topic = words[number % words.count]
        let key = "author\(number)y\(1990 + number % 35)\(topic)"
        let reference = Reference(
            type: "article", key: key,
            fields: [
                "author": "Author\(number), Ana and Second, Ben and Third, Cy",
                "title": "{The \(topic) of \(passage(number, length: 8))}",
                "date": "\(1990 + number % 35)-05-04", "journaltitle": "Journal of \(topic)",
                "doi": "10.1000/sample.\(number)",
            ])
        let added = Date(timeIntervalSinceReferenceDate: 780_000_000 + Double(number) * 60)
        let highlights = (0..<count).map { place in
            let line = Double(place % 40)
            return Highlight(
                id: "h\(place)", part: "main", page: place * 3 / max(count, 1),
                rects: (0..<2).map { Rect(x: 60.25, y: 760.5 - (line + Double($0)) * 14.2, w: 470.125, h: 12.75) },
                start: place * 90, length: 80, colour: place % 6 + 1, text: passage(number + place, length: 14),
                created: added.addingTimeInterval(Double(place)))
        }
        let thoughts = highlights.enumerated().filter { $0.offset % highlightsPerThought == 0 }
            .map { ($0.element.id, "On \(topic): \(passage(number * 7 + $0.offset, length: 20))") }
        return Paper(
            reference: reference, parts: [PDFPart(id: "main", file: "main.pdf", label: "Main text")],
            highlights: highlights, thoughts: Dictionary(uniqueKeysWithValues: thoughts),
            groups: number % 3 == 0 ? ["Aim \(number % 4 + 1)"] : [], added: added)
    }

    private static func write(_ paper: Paper, pdf: Data, in root: URL) throws {
        let folder = root.appending(path: paper.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try pdf.write(to: folder.appending(path: "main.pdf"))
        try Data(BibTeX.format(paper.reference).utf8).write(to: folder.appending(path: PaperFiles.entry))
        try PaperFiles.encode(PaperFiles.Manifest(added: paper.added, pdfs: paper.parts))
            .write(to: folder.appending(path: PaperFiles.manifest))
        try PaperFiles.encode(paper.highlights).write(to: folder.appending(path: PaperFiles.highlights))
        var note = NoteFile.new(for: paper.reference, groups: paper.groups)
        let order = paper.highlights.map(\.id)
        for highlight in paper.highlights {
            guard let thought = paper.thoughts[highlight.id] else { continue }
            note.setThought(thought, for: highlight, partLabel: nil, key: paper.id, order: order)
        }
        try Data(note.text.utf8).write(to: folder.appending(path: "\(paper.id).md"))
    }

    private static func passage(_ seed: Int, length: Int) -> String {
        (0..<length).map { words[(seed * 5 + $0 * 3 + $0 * $0) % words.count] }.joined(separator: " ")
    }
}
