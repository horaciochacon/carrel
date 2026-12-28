import Foundation
import Library

/// One entry in Zotero with its PDFs and what the user marked in them.
public struct ZoteroPaper: Sendable, Identifiable {
    public let id: Int
    public let title: String
    /// "Black et al."
    public let authors: String
    public let year: Int?
    /// In the form that `LibraryStore.bareDOI` gives.
    public let doi: String?
    /// Where it is in Zotero, for `Paper.source`.
    public let source: String
    /// The family name that stands first.
    public let firstAuthor: String?
    /// The paper itself first, if it is there, and then what goes with it.
    public let pdfs: [ZoteroPDF]
    public let collections: Set<Int>
    private let record: ZoteroRecord
    /// What the search looks through.
    private let words: [UInt8]

    init(id: Int, record: ZoteroRecord, pdfs: [ZoteroPDF], collections: Set<Int>) {
        self.id = id
        self.collections = collections
        self.record = record
        source = "zotero:\(record.key)"
        let marked = record.title
        title = marked.contains("<") ? marked.replacing(/<[^>]+>/, with: "") : marked
        year = record.date.first
        let typed = record.doi
        // Nearly all are plain already.
        doi = typed.isEmpty ? nil : typed.hasPrefix("10.") ? typed.lowercased() : DOI.typed(typed)
        let names = (record.authors.isEmpty ? record.editors : record.authors).map(\.main)
        authors = names.count > 2 ? "\(names[0]) et al." : names.joined(separator: " & ")
        firstAuthor = names.first
        let sorted = pdfs.map { pdf in
            var pdf = pdf
            pdf.isAppendix = Self.isAppendix(pdf.names, of: names + [marked])
            return pdf
        }
        // Of several copies, the one that the user has worked in, if it is there.
        let main = sorted.indices.filter { !sorted[$0].isAppendix }
            .max { (sorted[$0].file == nil ? 0 : 1, sorted[$0].marks.count) < (sorted[$1].file == nil ? 0 : 1, sorted[$1].marks.count) }
        self.pdfs = (main.map { [sorted[$0]] } ?? []) + sorted.indices.filter { $0 != main }.map { sorted[$0] }
        words = SearchText.fold((names + [year.map(String.init) ?? "", title, record.container]).joined(separator: "\n"))
    }

    /// A file often has the authors and the title as its name, which may speak of supplements itself.
    private static func isAppendix(_ names: [String], of paper: [String]) -> Bool {
        let words = words(names)
        guard isAppendix(words) else { return false }
        let own = Self.words(paper)
        return isAppendix(words.filter { word in !own.contains { $0.starts(with: word) } })
    }

    private static func isAppendix(_ words: [ArraySlice<UInt8>]) -> Bool {
        words.enumerated().contains { place, word in
            signs.contains(where: word.starts) || whole.contains { word.elementsEqual($0) }
                || word.starts(with: "mmc".utf8) && word.count > 3 && word.dropFirst(3).allSatisfy(\.isDigit)
                || word.elementsEqual("file".utf8) && place > 0 && words[place - 1].elementsEqual("additional".utf8)
        }
    }
    private static let signs = ["suppl", "supporting"].map { Array($0.utf8) }
    private static let whole = ["appendix", "appendices", "sapp"].map { Array($0.utf8) }

    private static func words(_ texts: [String]) -> [ArraySlice<UInt8>] {
        texts.flatMap { SearchText.fold($0).split { !($0 >= 0x80 || $0.isLetter || $0.isDigit) } }
    }

    /// The names Zotero has for what the user marked.
    public var marks: Set<String> { Set(pdfs.flatMap { $0.marks.map(\.key) }) }
    public var highlightCount: Int { pdfs.reduce(0) { $0 + $1.highlightCount } }

    /// - Parameter words: folded, and none of them empty.
    public func holds(_ words: [[UInt8]]) -> Bool { SearchText.holds(words, in: self.words) }

    /// Its details under the same rules as those from a registry.
    /// - Parameter used: citation keys already taken.
    public func reference(used: Set<String>) -> Reference { BibEntry.reference(record.item, used: used) }
}

public struct ZoteroPDF: Sendable {
    /// nil when it is not on this Mac, or is something else that can be marked, such as a web page.
    public let file: URL?
    /// Its title in Zotero, and its file.
    let names: [String]
    let marks: [ZoteroMark]
    public internal(set) var isAppendix = false

    public var highlightCount: Int { marks.count { !$0.isDrawing } }
    /// Lines drawn by hand, which only Zotero can show.
    public var drawingCount: Int { marks.count(where: \.isDrawing) }

    /// What the user marked, with what they wrote about it.
    /// - Parameters:
    ///   - known: the names Zotero has for those that are not wanted again.
    ///   - taken: ids that others in the paper have.
    public func highlights(part: String, but known: Set<String>, taken: Set<String>) -> [(highlight: Highlight, comment: String?)] {
        var taken = taken
        return marks.filter { !known.contains($0.key) }.compactMap { mark in
            guard let highlight = mark.highlight(id: Highlight.newID(besides: taken), part: part) else { return nil }
            taken.insert(highlight.id)
            let comment = mark.comment.trimmingCharacters(in: .whitespacesAndNewlines)
            return (highlight, comment.isEmpty ? nil : comment)
        }
    }
}

/// An annotation, as Zotero stores it.
struct ZoteroMark: Sendable {
    let key: String
    let kind: Int
    let text, comment, colour, position, added: String

    private static let drawing = 4
    var isDrawing: Bool { kind == Self.drawing }

    /// In pages from 0 and the page's own coordinates, as Carrel has them too.
    private struct Position: Decodable {
        let pageIndex: Int
        let rects: [[Double]]?
    }

    /// - Returns: nil for a drawing, or when nothing says where it is.
    func highlight(id: String, part: String) -> Highlight? {
        guard !isDrawing, let place = try? JSONDecoder().decode(Position.self, from: Data(position.utf8)), place.pageIndex >= 0 else {
            return nil
        }
        let rects = (place.rects ?? []).filter { $0.count == 4 }.map { corner in
            Rect(x: min(corner[0], corner[2]), y: min(corner[1], corner[3]), w: abs(corner[2] - corner[0]), h: abs(corner[3] - corner[1]))
        }
        guard !rects.isEmpty else { return nil }
        let created = try? Date(
            added, strategy: Date.ISO8601FormatStyle(dateTimeSeparator: .space).year().month().day().time(includingFractionalSeconds: false)
        )
        return Highlight(
            id: id, part: part, page: place.pageIndex, rects: rects, start: nil, length: nil, colour: Self.nearest(to: colour),
            text: text.trimmingCharacters(in: .whitespacesAndNewlines), created: created ?? Date(), zotero: key)
    }

    /// The colours of highlights in Zotero that Carrel has as well, in Carrel's order.
    private static let colours = [0xFFD400, 0x5FB236, 0x2EA8E5, 0xE56EEE, 0xA28AE5, 0xFF6666]

    /// The number of the colour that looks most like it.
    static func nearest(to colour: String) -> Int {
        guard let value = Int(colour.drop { $0 == "#" }, radix: 16) else { return 1 }
        func distance(_ other: Int) -> Int {
            [16, 8, 0].reduce(0) { sum, shift in
                let difference = (value >> shift & 0xFF) - (other >> shift & 0xFF)
                return sum + difference * difference
            }
        }
        return (colours.indices.min { distance(colours[$0]) < distance(colours[$1]) } ?? 0) + 1
    }
}

/// In folded text.
extension UInt8 {
    fileprivate var isLetter: Bool { UInt8(ascii: "a")...UInt8(ascii: "z") ~= self }
    fileprivate var isDigit: Bool { UInt8(ascii: "0")...UInt8(ascii: "9") ~= self }
}
