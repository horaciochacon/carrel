import Foundation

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

    static func date(_ text: String) -> Date? { ownDate(text) ?? anyDate(text) }

    /// One as `text` writes it, much sooner than Foundation reads it. There is one for every highlight.
    /// - Returns: nil for all others, right or wrong.
    private static func ownDate(_ text: String) -> Date? {
        var text = text
        return text.withUTF8 { bytes in
            let form = "0000-00-00T00:00:00".utf8
            guard bytes.count > form.count, bytes.last == UInt8(ascii: "Z") else { return nil }
            func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }
            guard zip(bytes, form).allSatisfy({ $1 == UInt8(ascii: "0") ? isDigit($0) : $0 == $1 }) else { return nil }
            func number(_ places: Range<Int>) -> Int { bytes[places].reduce(0) { $0 * 10 + Int($1 - UInt8(ascii: "0")) } }
            let (year, month, day) = (number(0..<4), number(5..<7), number(8..<10))
            let (hour, minute, second) = (number(11..<13), number(14..<16), number(17..<19))
            let isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
            guard year >= 1900, (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
            guard day >= 1, day <= (month == 2 && isLeap ? 29 : monthLengths[month - 1]) else { return nil }

            var fraction = 0.0
            if bytes.count > form.count + 1 {
                let decimals = bytes[(form.count + 1)...].dropLast()
                // Few enough that the one division gives the nearest number there is.
                guard bytes[form.count] == UInt8(ascii: "."), (1...15).contains(decimals.count), decimals.allSatisfy(isDigit)
                else { return nil }
                fraction = Double(number(decimals.indices)) / HighlightsReader.powers[decimals.count]
            }

            // `Date` counts from the start of 2001.
            func leapDays(before year: Int) -> Int { (year - 1) / 4 - (year - 1) / 100 + (year - 1) / 400 }
            var days = (year - 2001) * 365 + leapDays(before: year) - leapDays(before: 2001)
            days += monthLengths[..<(month - 1)].reduce(0, +) + (month > 2 && isLeap ? 1 : 0) + day - 1
            return Date(timeIntervalSinceReferenceDate: Double(((days * 24 + hour) * 60 + minute) * 60 + second) + fraction)
        }
    }

    private static let monthLengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

    private static func anyDate(_ text: String) -> Date? {
        guard let point = text.firstIndex(of: ".") else { return try? Date(text, strategy: .iso8601) }
        let decimals = text[text.index(after: point)...].prefix { $0.isASCII && $0.isNumber }
        guard let fraction = Double("0.\(decimals)"),
            let whole = try? Date(text[..<point] + text[decimals.endIndex...], strategy: .iso8601)
        else { return nil }
        return Date(timeIntervalSinceReferenceDate: whole.timeIntervalSinceReferenceDate + fraction)
    }
}
