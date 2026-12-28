import Foundation

/// The files in a paper's folder, and the format of the two that only the app writes.
package enum PaperFiles {
    package static let entry = "entry.bib"
    package static let manifest = "paper.json"
    package static let highlights = "highlights.json"
    private static let version = 1

    /// `paper.json`.
    package struct Manifest: Codable, Equatable, Versioned {
        package var version = PaperFiles.version
        package var added: Date
        package var pdfs: [PDFPart]
        /// Where the paper came from, such as "doi", "pdf" or "typed".
        package var source: String?
        /// The DOI that the open archives were asked about, once they have answered.
        package var searched: String?

        enum CodingKeys: String, CodingKey, CaseIterable { case version, added, pdfs, source, searched }

        package init(added: Date, pdfs: [PDFPart], source: String? = nil, searched: String? = nil) {
            self.added = added
            self.pdfs = pdfs
            self.source = source
            self.searched = searched
        }

        init(_ paper: Paper) { self.init(added: paper.added, pdfs: paper.parts, source: paper.source, searched: paper.searched) }
    }

    private protocol Versioned { var version: Int { get } }
    private struct Version: Decodable { let version: Int }
    private struct Highlights: Decodable, Versioned {
        let version: Int
        let highlights: [Highlight]

        enum CodingKeys: String, CodingKey, CaseIterable { case version, highlights }
    }

    /// Why a file cannot be used, in words for the user.
    struct Unusable: Error { let why: String }

    // MARK: Writing

    /// - Parameter old: the file as it is, for the fields in it that this version does not know.
    package static func encode(_ manifest: Manifest, keeping old: Data? = nil) throws -> Data {
        let encoder = encoder()
        encoder.outputFormatting.insert(.prettyPrinted)
        var new = try JSONValue(encoder.encode(manifest))
        if let old = try old.map({ try readAgain($0, name: Self.manifest) }) {
            new.keepFields(of: old, but: Manifest.CodingKeys.allCases)
            new["pdfs"]?.keepFieldsOfItems(in: old["pdfs"], but: PDFPart.CodingKeys.allCases)
        }
        return try encoder.encode(new) + Data("\n".utf8)
    }

    /// One highlight to a line, so that two versions of the file can be compared.
    /// - Parameter old: the file as it is, for the fields in it that this version does not know.
    package static func encode(_ highlights: [Highlight], keeping old: Data? = nil) throws -> Data {
        let encoder = encoder()
        let more = try old.map(moreFields)
        var data = Data(#"{"version":\#(version),"#.utf8)
        for field in try fields(more?.fields ?? [:], encoder) { data += field + Data(",".utf8) }
        data += Data(#""highlights":["#.utf8)
        for (place, highlight) in highlights.enumerated() {
            data += Data((place == 0 ? "\n" : ",\n").utf8)
            var line = try encoder.encode(highlight)
            if let more = more?.items[highlight.id] {
                line.removeLast()
                for field in try fields(more, encoder) { line += Data(",".utf8) + field }
                line += Data("}".utf8)
            }
            data += line
        }
        return data + Data("\n]}\n".utf8)
    }

    /// Each as `"name":value`, by name.
    private static func fields(_ fields: [String: JSONValue], _ encoder: JSONEncoder) throws -> [Data] {
        try fields.sorted { $0.key < $1.key }.map { try encoder.encode($0.key) + Data(":".utf8) + encoder.encode($0.value) }
    }

    /// The fields in it that are not known would be lost if it could not be read.
    private static func readAgain(_ data: Data, name: String) throws(LibraryError) -> JSONValue {
        do { return try JSONValue(keeping: data) } catch { throw .unreadable(file: name, why: error.why) }
    }

    /// What `highlights.json` has in it that `Highlights` does not read.
    private static func moreFields(in data: Data) throws(LibraryError) -> MoreFields {
        guard let more = try? JSONDecoder().decode(MoreFields.self, from: data) else {
            throw .unreadable(file: highlights, why: "It is damaged or not complete.")
        }
        if more.fields.isEmpty && more.items.isEmpty { return more }
        do { try JSONValue.checkNumbers(in: data) } catch { throw .unreadable(file: highlights, why: error.why) }
        return more
    }

    /// Reading all of a large file as any JSON takes long, so this reads only what is not known.
    private struct MoreFields: Decodable {
        var fields: [String: JSONValue] = [:]
        /// By the highlight's id, for those that have any.
        var items: [String: [String: JSONValue]] = [:]

        private struct Name: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        private static let known = Set(Highlights.CodingKeys.allCases.map(\.stringValue))
        private static let knownOfItems = Set(Highlight.CodingKeys.allCases.map(\.stringValue))

        init(from decoder: any Decoder) throws {
            let file = try decoder.container(keyedBy: Name.self)
            fields = try Self.fields(of: file, but: Self.known)
            var list = try file.nestedUnkeyedContainer(forKey: Name(stringValue: Highlights.CodingKeys.highlights.stringValue))
            while !list.isAtEnd {
                let item = try list.nestedContainer(keyedBy: Name.self)
                let more = try Self.fields(of: item, but: Self.knownOfItems)
                if !more.isEmpty { items[try item.decode(String.self, forKey: Name(stringValue: "id"))] = more }
            }
        }

        private static func fields(of container: KeyedDecodingContainer<Name>, but known: Set<String>) throws -> [String: JSONValue] {
            var fields: [String: JSONValue] = [:]
            for name in container.allKeys where !known.contains(name.stringValue) {
                fields[name.stringValue] = try container.decode(JSONValue.self, forKey: name)
            }
            return fields
        }
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Timestamp.text(date))
        }
        return encoder
    }

    // MARK: Reading

    static func manifest(from data: Data) throws(Unusable) -> Manifest {
        let manifest = try decode(Manifest.self, from: data)
        for part in manifest.pdfs {
            // Removing a part must never reach the user's other files.
            guard isPlain(part.file), part.file.lowercased().hasSuffix(".pdf")
            else {
                throw Unusable(why: "“\(part.file)” is not the name of a PDF in this folder.")
            }
            if let original = part.original, !isPlain(original) || !isOriginal(original) {
                throw Unusable(why: "“\(original)” is not the name of a Word file in this folder.")
            }
        }
        guard Set(manifest.pdfs.map(\.id)).count == manifest.pdfs.count else {
            throw Unusable(why: "Two PDFs have the same id.")
        }
        return manifest
    }

    private static func isPlain(_ name: String) -> Bool { !name.hasPrefix(".") && !name.utf8.contains(UInt8(ascii: "/")) }

    /// Of the Word files that a PDF may be made from. None of the app's own files ends like this.
    package static let originalTypes: Set = ["docx", "doc", "rtf", "odt"]
    static func isOriginal(_ name: String) -> Bool { originalTypes.contains((name as NSString).pathExtension.lowercased()) }

    static func highlights(from data: Data) throws(Unusable) -> [Highlight] {
        try decode(Highlights.self, from: data).highlights
    }

    private static func decode<T: Decodable & Versioned>(_ type: T.Type, from data: Data) throws(Unusable) -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            guard let date = Timestamp.date(try container.decode(String.self)) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "A date cannot be read.")
            }
            return date
        }
        let newer = Unusable(why: "It was made by a newer version of Carrel.")
        do {
            let file = try decoder.decode(type, from: data)
            if file.version == version { return file }
        } catch  where (try? decoder.decode(Version.self, from: data)).map({ $0.version != version }) == true {
            throw newer
        } catch DecodingError.keyNotFound(let key, _) {
            throw Unusable(why: "“\(key.stringValue)” is missing.")
        } catch DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context) {
            throw Unusable(why: "“\(context.codingPath.last?.stringValue ?? "")” has the wrong kind of value.")
        } catch {
            throw Unusable(why: "It is damaged or not complete.")
        }
        throw newer
    }
}

/// Dates as ISO 8601 text, with as many decimals as it takes to give back the very same `Date`.
enum Timestamp {
    static func text(_ date: Date) -> String {
        let seconds = date.timeIntervalSinceReferenceDate
        var whole = seconds.rounded(.down)
        var billionths = Int(((seconds - whole) * 1e9).rounded())
        if billionths == 1_000_000_000 { (whole, billionths) = (whole + 1, 0) }
        let text = Date(timeIntervalSinceReferenceDate: whole).ISO8601Format()
        guard billionths > 0 else { return text }
        var decimals = String(billionths)
        decimals = String(repeating: "0", count: 9 - decimals.count) + decimals
        while decimals.last == "0" { decimals.removeLast() }
        return "\(text.dropLast()).\(decimals)Z"
    }

    static func date(_ text: String) -> Date? {
        guard let point = text.firstIndex(of: ".") else { return try? Date(text, strategy: .iso8601) }
        let decimals = text[text.index(after: point)...].prefix { $0.isASCII && $0.isNumber }
        guard let fraction = Double("0.\(decimals)"),
            let whole = try? Date(text[..<point] + text[decimals.endIndex...], strategy: .iso8601)
        else { return nil }
        return Date(timeIntervalSinceReferenceDate: whole.timeIntervalSinceReferenceDate + fraction)
    }
}
