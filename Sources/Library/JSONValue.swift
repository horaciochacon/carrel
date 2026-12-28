import Foundation

/// Any JSON, for the fields that a file has and this version of the app does not know. They
/// may come from a newer version or from the user, and are written back as they were.
enum JSONValue: Codable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    /// Holds more digits than a `Double`, though not every size.
    case decimal(Decimal)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(_ data: Data) throws { self = try JSONDecoder().decode(JSONValue.self, from: data) }

    /// A file that is about to be written again.
    /// - Throws: `Unusable` when something in it would not come back as it is.
    init(keeping data: Data) throws(PaperFiles.Unusable) {
        try Self.checkNumbers(in: data)
        do { self = try JSONValue(data) } catch { throw PaperFiles.Unusable(why: "It is damaged or not complete.") }
    }

    /// - Throws: `Unusable` when there is a number that would be written back as another.
    static func checkNumbers(in data: Data) throws(PaperFiles.Unusable) {
        for number in riskyNumbers(in: data) where !survives(number) {
            throw PaperFiles.Unusable(why: "The number \(number.prefix(60)) in it has more digits than the app can keep.")
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Decimal.self) {
            // Asked for an `Int` itself, the decoder rounds 4896203428349240.4978 to one.
            let whole = NSDecimalNumber(decimal: value).intValue
            self = Decimal(whole) == value ? .int(whole) : .decimal(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .decimal(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    subscript(name: String) -> JSONValue? {
        get {
            guard case .object(let fields) = self else { return nil }
            return fields[name]
        }
        set {
            guard case .object(var fields) = self else { return }
            fields[name] = newValue
            self = .object(fields)
        }
    }

    // MARK: Numbers

    /// Those that may not come back as they are: with more digits than a `Double` is sure to keep,
    /// or with an exponent. They are as they are written, without those inside strings.
    private static func riskyNumbers(in data: Data) -> [String] {
        var numbers: [String] = []
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var place = 0
            while place < bytes.count {
                let byte = bytes[place]
                if byte == UInt8(ascii: "\"") {
                    place += 1
                    while place < bytes.count, bytes[place] != UInt8(ascii: "\"") {
                        place += bytes[place] == UInt8(ascii: "\\") ? 2 : 1
                    }
                    place += 1
                } else if isDigit(byte) || byte == UInt8(ascii: "-") {
                    let start = place
                    var digits = 0
                    var hasExponent = false
                    while place < bytes.count, isDigit(bytes[place]) || "+-.eE".utf8.contains(bytes[place]) {
                        if isDigit(bytes[place]) { digits += 1 }
                        hasExponent = hasExponent || bytes[place] | 0x20 == UInt8(ascii: "e")
                        place += 1
                    }
                    if digits > 15 || hasExponent {
                        numbers.append(String(decoding: bytes[start..<place], as: UTF8.self))
                    }
                } else {
                    place += 1
                }
            }
        }
        return numbers
    }

    private static func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }

    private static func survives(_ number: String) -> Bool {
        guard let before = Digits(number) else { return false }
        // A `Decimal` holds these as they are, and looking at every one would take long.
        if before.digits.count <= 38, (-120...80).contains(before.exponent) { return true }
        guard let value = try? JSONValue(Data(number.utf8)), let written = try? JSONEncoder().encode(value) else { return false }
        return before == Digits(String(decoding: written, as: UTF8.self))
    }

    /// The same for 1200, 1.2e3 and 1200.0.
    private struct Digits: Equatable {
        var isNegative: Bool
        /// Without the noughts at either end.
        var digits: Substring
        /// Of the last digit.
        var exponent: Int

        /// - Returns: nil when the exponent is larger than any number the app can keep has.
        init?(_ number: String) {
            let halves = number.split(maxSplits: 1, omittingEmptySubsequences: false) { $0 == "e" || $0 == "E" }
            guard let mantissa = halves.first else { return nil }
            exponent = 0
            if halves.count > 1 {
                guard let written = Int(halves[1]), (-400...400).contains(written) else { return nil }
                exponent = written
            }
            isNegative = mantissa.first == "-"
            let sides = mantissa.drop { $0 == "-" }.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            let fraction = sides.count > 1 ? sides[1] : ""
            let all = (sides.first ?? "") + fraction
            digits = Substring(all).drop { $0 == "0" }
            exponent -= fraction.count
            while digits.last == "0" {
                digits.removeLast()
                exponent += 1
            }
            // Nought has no size, and its sign says nothing.
            if digits.isEmpty { (isNegative, exponent) = (false, 0) }
        }
    }

    // MARK: Fields the app does not know

    func fields(but known: [some CodingKey]) -> [String: JSONValue] {
        guard case .object(let fields) = self else { return [:] }
        let known = Set(known.map(\.stringValue))
        return fields.filter { !known.contains($0.key) }
    }

    /// Takes over the fields of `old`, except for the known ones, which the app has set itself.
    mutating func keepFields(of old: JSONValue, but known: [some CodingKey]) {
        for (name, value) in old.fields(but: known) { self[name] = value }
    }

    /// Does the same for each item of a list, told apart by `id`.
    mutating func keepFieldsOfItems(in old: JSONValue?, but known: [some CodingKey]) {
        guard case .array(let items) = self, let old else { return }
        let before = old.itemsByID
        self = .array(
            items.map { item in
                var item = item
                if case .string(let id) = item["id"], let old = before[id] { item.keepFields(of: old, but: known) }
                return item
            })
    }

    private var itemsByID: [String: JSONValue] {
        guard case .array(let items) = self else { return [:] }
        let pairs = items.compactMap { item -> (String, JSONValue)? in
            guard case .string(let id) = item["id"] else { return nil }
            return (id, item)
        }
        return Dictionary(pairs) { $1 }
    }
}
