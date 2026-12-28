import Foundation

/// Text as it is compared when searching: lower case, without accents, and with the marks that
/// typesetting puts in papers but nobody types, such as curly quotes and joined letters, made plain.
public enum SearchText {
    /// - Returns: UTF-8, which is much quicker to look through than a String.
    public static func fold(_ text: String) -> [UInt8] {
        var folded: [UInt8] = []
        folded.reserveCapacity(text.utf8.count)
        // Few letters need Unicode's rules, which take long. Those beside each other are taken
        // together, as marks may have to change places.
        var others = String.UnicodeScalarView()
        func foldOthers() {
            guard !others.isEmpty else { return }
            folded += foldAny(String(others))
            others = String.UnicodeScalarView()
        }
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                foldOthers()
                folded.append(fold(UInt8(scalar.value)))
            } else if let spelt = spelt[scalar] {
                foldOthers()
                folded += spelt.utf8
            } else {
                others.append(scalar)
            }
        }
        foldOthers()
        return folded
    }

    /// The same for one ASCII character, for those who go through a text letter by letter.
    public static func fold(_ ascii: UInt8) -> UInt8 {
        ascii >= UInt8(ascii: "A") && ascii <= UInt8(ascii: "Z") ? ascii | 0x20 : ascii
    }

    /// - Parameters:
    ///   - text: folded, as the words are.
    ///   - words: none of them empty.
    /// - Returns: whether every word is somewhere in the text, also inside a longer one.
    public static func holds(_ words: [[UInt8]], in text: [UInt8]) -> Bool {
        text.withUnsafeBytes { text in
            words.allSatisfy { word in
                word.withUnsafeBytes { word in
                    guard let start = text.baseAddress, let first = word.baseAddress else { return false }
                    return memmem(start, text.count, first, word.count) != nil
                }
            }
        }
    }

    private static func foldAny(_ text: String) -> String.UTF8View {
        var plain = ""
        for scalar in text.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars {
            if scalar.isASCII {
                plain.unicodeScalars.append(scalar)
            } else if let spelt = spelt[scalar] {
                plain += spelt
            } else if scalar.properties.generalCategory != .nonspacingMark {
                plain.unicodeScalars.append(scalar)
            }
        }
        return plain.utf8
    }

    /// What Unicode does not take apart itself. The soft hyphen marks where a word may be split.
    private static let spelt: [Unicode.Scalar: String] = [
        "ß": "ss", "ø": "o", "ł": "l", "đ": "d", "æ": "ae", "œ": "oe", "ı": "i", "ς": "σ",
        "\u{2010}": "-", "\u{2011}": "-", "–": "-", "—": "-", "−": "-", "\u{AD}": "",
        "‘": "'", "’": "'", "“": "\"", "”": "\"",
    ]
}
