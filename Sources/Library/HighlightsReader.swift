import Foundation

/// Reads `highlights.json` as the app writes it. `JSONDecoder` takes several times as long, and cannot
/// make much use of more cores, as it looks up types for every number in a table that all threads
/// share. These files are most of what is read at the start.
///
/// It gives up at anything out of the ordinary, such as a field it does not know, and never guesses.
/// `JSONDecoder` then has the say, on what the file holds and on what is wrong with it.
struct HighlightsReader {
    private let bytes: [UInt8]
    private var place = 0

    private struct GivesUp: Error {}

    /// - Returns: nil when it gives up.
    static func highlights(from data: Data, version: Int) -> [Highlight]? {
        var reader = HighlightsReader(bytes: [UInt8](data))
        return try? reader.file(version)
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    // MARK: What is in the file

    private mutating func file(_ version: Int) throws(GivesUp) -> [Highlight] {
        var found: Int?
        var highlights: [Highlight]?
        try fields { reader, name throws(GivesUp) in
            switch name {
            case "version": try reader.set(&found, to: reader.whole())
            case "highlights":
                try reader.set(&highlights, to: reader.list { reader throws(GivesUp) in try reader.highlight() })
            default: throw GivesUp()
            }
        }
        skipSpace()
        guard place == bytes.count, found == version, let highlights else { throw GivesUp() }
        return highlights
    }

    private mutating func highlight() throws(GivesUp) -> Highlight {
        var id, part, text, zotero: String?
        var page, start, length, colour: Int?
        var rects: [Rect]?
        var created: Date?
        var notFound: Bool?
        try fields { reader, name throws(GivesUp) in
            guard let key = Highlight.CodingKeys(rawValue: name) else { throw GivesUp() }
            switch key {
            case .id: try reader.set(&id, to: reader.string())
            case .part: try reader.set(&part, to: reader.string())
            case .page: try reader.set(&page, to: reader.whole())
            case .rects: try reader.set(&rects, to: reader.list { reader throws(GivesUp) in try reader.rect() })
            case .start: try reader.set(&start, to: reader.whole())
            case .length: try reader.set(&length, to: reader.whole())
            case .colour: try reader.set(&colour, to: reader.whole())
            case .text: try reader.set(&text, to: reader.string())
            case .created: try reader.set(&created, to: reader.date())
            case .notFound: try reader.set(&notFound, to: reader.truth())
            case .zotero: try reader.set(&zotero, to: reader.string())
            }
        }
        guard let id, let part, let page, let rects, let colour, let text, let created else { throw GivesUp() }
        return Highlight(
            id: id, part: part, page: page, rects: rects, start: start, length: length, colour: colour, text: text,
            created: created, notFound: notFound, zotero: zotero)
    }

    private mutating func rect() throws(GivesUp) -> Rect {
        var x, y, w, h: Double?
        try fields { reader, name throws(GivesUp) in
            switch name {
            case "x": try reader.set(&x, to: reader.number())
            case "y": try reader.set(&y, to: reader.number())
            case "w": try reader.set(&w, to: reader.number())
            case "h": try reader.set(&h, to: reader.number())
            default: throw GivesUp()
            }
        }
        guard let x, let y, let w, let h else { throw GivesUp() }
        return Rect(x: x, y: y, w: w, h: h)
    }

    /// A field that is there twice is for `JSONDecoder` to choose from.
    private func set<Value>(_ field: inout Value?, to value: Value) throws(GivesUp) {
        guard field == nil else { throw GivesUp() }
        field = value
    }

    private mutating func date() throws(GivesUp) -> Date {
        guard let date = Timestamp.date(try string()) else { throw GivesUp() }
        return date
    }

    // MARK: JSON

    private mutating func fields(_ read: (inout Self, String) throws(GivesUp) -> Void) throws(GivesUp) {
        try items(from: "{", to: "}") { reader throws(GivesUp) in
            let name = try reader.string()
            try reader.expect(":")
            try read(&reader, name)
        }
    }

    private mutating func list<Item>(_ read: (inout Self) throws(GivesUp) -> Item) throws(GivesUp) -> [Item] {
        var list: [Item] = []
        try items(from: "[", to: "]") { reader throws(GivesUp) in list.append(try read(&reader)) }
        return list
    }

    private mutating func items(
        from start: Unicode.Scalar, to end: Unicode.Scalar, _ read: (inout Self) throws(GivesUp) -> Void
    ) throws(GivesUp) {
        try expect(start)
        if take(end) { return }
        repeat { try read(&self) } while take(",")
        try expect(end)
    }

    private mutating func string() throws(GivesUp) -> String {
        try expect("\"")
        let start = place
        while let byte = next, byte != UInt8(ascii: "\"") {
            if byte == UInt8(ascii: "\\") { return try escapedString(from: start) }
            guard byte >= 0x20 else { throw GivesUp() }
            place += 1
        }
        guard next != nil, let text = String(validating: bytes[start..<place], as: UTF8.self) else { throw GivesUp() }
        place += 1
        return text
    }

    private mutating func escapedString(from start: Int) throws(GivesUp) -> String {
        var plain = Array(bytes[start..<place])
        while let byte = next, byte != UInt8(ascii: "\"") {
            place += 1
            guard byte == UInt8(ascii: "\\") else {
                guard byte >= 0x20 else { throw GivesUp() }
                plain.append(byte)
                continue
            }
            switch next.map(Unicode.Scalar.init) {
            case "\"": plain.append(UInt8(ascii: "\""))
            case "\\": plain.append(UInt8(ascii: "\\"))
            case "/": plain.append(UInt8(ascii: "/"))
            case "n": plain.append(UInt8(ascii: "\n"))
            case "r": plain.append(UInt8(ascii: "\r"))
            case "t": plain.append(UInt8(ascii: "\t"))
            default: throw GivesUp()
            }
            place += 1
        }
        guard next != nil, let text = String(validating: plain, as: UTF8.self) else { throw GivesUp() }
        place += 1
        return text
    }

    private mutating func truth() throws(GivesUp) -> Bool {
        skipSpace()
        for (word, value) in [("true", true), ("false", false)] where bytes[place...].starts(with: word.utf8) {
            place += word.utf8.count
            return value
        }
        throw GivesUp()
    }

    private mutating func whole() throws(GivesUp) -> Int {
        guard let number = Int(exactly: try number()), abs(number) < 1 << 53 else { throw GivesUp() }
        return number
    }

    private mutating func number() throws(GivesUp) -> Double {
        skipSpace()
        let start = place
        let isNegative = take("-")
        var digits: UInt64 = 0
        var count = 0
        func add(_ byte: UInt8) {
            // More would not fit, and are read again from the text.
            if count < 19 { digits = digits * 10 + UInt64(byte - UInt8(ascii: "0")) }
            count += 1
        }
        let first = next
        while let digit = nextDigit { add(digit) }
        // JSON has no 012.
        guard count == 1 || count > 1 && first != UInt8(ascii: "0") else { throw GivesUp() }
        var decimals = 0
        if next == UInt8(ascii: ".") {
            place += 1
            let whole = count
            while let digit = nextDigit { add(digit) }
            decimals = count - whole
            guard decimals > 0 else { throw GivesUp() }
        }
        if next == UInt8(ascii: "e") || next == UInt8(ascii: "E") { throw GivesUp() }
        // Both can be held without rounding, so the one division gives the nearest number there is.
        if count < 19, digits < 1 << 53, decimals < Self.powers.count {
            let size = Double(digits) / Self.powers[decimals]
            return isNegative ? -size : size
        }
        guard let number = Double(String(decoding: bytes[start..<place], as: UTF8.self)), number.isFinite else { throw GivesUp() }
        return number
    }

    /// Of ten, as far as a `Double` holds them exactly.
    static let powers: [Double] = [
        1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
    ]

    // MARK: Bytes

    private var next: UInt8? { place < bytes.count ? bytes[place] : nil }

    private var nextDigit: UInt8? {
        mutating get {
            guard let byte = next, byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
            place += 1
            return byte
        }
    }

    private mutating func skipSpace() {
        while let byte = next, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { place += 1 }
    }

    private mutating func take(_ sign: Unicode.Scalar) -> Bool {
        skipSpace()
        guard next == UInt8(ascii: sign) else { return false }
        place += 1
        return true
    }

    private mutating func expect(_ sign: Unicode.Scalar) throws(GivesUp) {
        guard take(sign) else { throw GivesUp() }
    }
}
