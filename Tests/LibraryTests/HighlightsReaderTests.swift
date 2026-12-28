import Foundation
import Testing

@testable import Library

private let marks = [
    Highlight(
        id: "h1", part: "main", page: 3, rects: [Rect(x: 60.25, y: 746.299_999_999_999_9, w: 1.0 / 3, h: 12)], start: 10, length: 9,
        colour: 2, text: "“Niche”, \"n\\a/b\"\nnaïve 🌍\t—", created: Date(timeIntervalSinceReferenceDate: 600_000_000.123_456_7)),
    Highlight(
        id: "h2", part: "si", page: 0, rects: [], start: nil, length: nil, colour: 6, text: "",
        created: Date(timeIntervalSinceReferenceDate: -5), notFound: true, zotero: "AB12"),
]

/// What the file says, read in the usual way.
private func decoded(_ data: Data) -> [Highlight]? {
    struct File: Decodable {
        let version: Int
        let highlights: [Highlight]
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
        let container = try decoder.singleValueContainer()
        guard let date = Timestamp.date(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "")
        }
        return date
    }
    guard let file = try? decoder.decode(File.self, from: data), file.version == 1 else { return nil }
    return file.highlights
}

/// Anything else would only be slower, and nobody would know.
@Test func theQuickReaderReadsWhatTheAppWrites() throws {
    #expect(try HighlightsReader.highlights(from: PaperFiles.encode(marks), version: 1) == marks)
    #expect(try HighlightsReader.highlights(from: PaperFiles.encode([]), version: 1) == [])
}

@Test func theQuickReaderNeverReadsAnythingElseThanJSONDecoder() throws {
    let file = Array(try PaperFiles.encode(marks))
    for place in file.indices {
        for change in ["", "0", "-", ".", "\"", "\\", ",", "}", " ", "e", "1:", "\u{1}"] {
            var other = file
            other.replaceSubrange(place...place, with: change.utf8)
            if let read = HighlightsReader.highlights(from: Data(other), version: 1) {
                #expect(read == decoded(Data(other)), "\(String(decoding: other, as: UTF8.self))")
            }
        }
        #expect(HighlightsReader.highlights(from: Data(file[..<place]), version: 1) == nil || file[place...].allSatisfy { $0 == 0x0A })
    }
}

/// These are right too, only not as the app writes them.
@Test(arguments: [
    (#""page":3"#, #""page":3,"by":{"n":[1,null]}"#), (#""page":3"#, #""page":3e0"#), (#""page":3"#, #""page":3,"notFound":null"#),
    ("naïve", #"na\u00efve"#),
])
func theQuickReaderLeavesTheRestToJSONDecoder(old: String, new: String) throws {
    let text = String(decoding: try PaperFiles.encode(marks), as: UTF8.self).replacing(old, with: new)
    #expect(text.contains(new) && HighlightsReader.highlights(from: Data(text.utf8), version: 1) == nil)
    #expect(try PaperFiles.highlights(from: Data(text.utf8)) == marks)
}

@Test func datesAreReadAsFoundationReadsThem() {
    var texts = (0..<3000).map { Date(timeIntervalSinceReferenceDate: Double($0 * 2_800_001 - 3_000_000_000)).ISO8601Format() }
    for year in [1900, 1999, 2000, 2023, 2024, 2100] {
        for day in ["02-28", "02-29", "02-30", "03-01", "04-31", "12-31", "13-01", "00-10", "01-00"] {
            texts.append("\(year)-\(day)T23:59:59Z")
        }
    }
    texts += [
        "2020-01-01T24:00:00Z", "2020-01-01T00:60:00Z", "2020-01-01 00:00:00Z", "2020-01-01T00:00:00", "2020-01-01T00:00:00+01:00", "Z", "",
    ]
    for text in texts { #expect(Timestamp.date(text) == (try? Date(text, strategy: .iso8601)), "\(text)") }
}
