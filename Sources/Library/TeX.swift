import Foundation

/// Turns the TeX found in reference fields into plain text. It knows the accents, letters and
/// punctuation that references use, and the Greek and maths that titles use; any other command is
/// dropped and its argument kept.
enum TeX {
    private static let accents: [String: Unicode.Scalar] = [
        "'": "\u{301}", "`": "\u{300}", "^": "\u{302}", "\"": "\u{308}", "~": "\u{303}",
        "=": "\u{304}", ".": "\u{307}", "c": "\u{327}", "v": "\u{30C}", "u": "\u{306}",
        "H": "\u{30B}", "k": "\u{328}", "r": "\u{30A}", "d": "\u{323}", "b": "\u{331}",
    ]

    private static let symbols: [String: String] = [
        "o": "ø", "O": "Ø", "l": "ł", "L": "Ł", "ss": "ß", "ae": "æ", "AE": "Æ", "oe": "œ",
        "OE": "Œ", "aa": "å", "AA": "Å", "i": "ı", "j": "ȷ", "textendash": "–",
        "textemdash": "—", "textquoteright": "’", "textquoteleft": "‘", "ldots": "…",
        "dots": "…", "TeX": "TeX", "LaTeX": "LaTeX", "textbraceleft": "{", "textbraceright": "}",
        "textbackslash": "\\",
    ]

    /// Unlike the symbols above, these keep the space after them: "\alpha diversity" and
    /// "5 \times 10" are read as two words and as a spaced product.
    private static let maths: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε",
        "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ", "sigma": "σ",
        "tau": "τ", "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ",
        "omega": "ω", "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "times": "×", "pm": "±", "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "approx": "≈",
        "neq": "≠", "sim": "∼", "cdot": "·", "rightarrow": "→", "to": "→", "infty": "∞",
    ]

    static func plain(_ value: String) -> String {
        if isPlain(value) { return value }
        var reader = Reader(characters: Array(value))
        return reader.text()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .precomposedStringWithCanonicalMapping
    }

    /// Whether it is ASCII without any TeX, and with one space at most between words. Many fields are,
    /// and there is nothing to change in them.
    private static func isPlain(_ value: String) -> Bool {
        var before = UInt8(ascii: " ")
        for byte in value.utf8 {
            guard byte >= UInt8(ascii: " "), byte < 0x7F else { return false }
            switch Unicode.Scalar(byte) {
            case "\\", "{", "}", "$", "~": return false
            // Two of them make one longer sign.
            case " ", "-", "'", "`": if byte == before { return false }
            default: break
            }
            before = byte
        }
        return before != UInt8(ascii: " ") || value.isEmpty
    }

    private struct Reader {
        let characters: [Character]
        var position = 0

        var peek: Character? { position < characters.count ? characters[position] : nil }

        mutating func next() -> Character? {
            defer { position += 1 }
            return peek
        }

        /// Everything up to the end, or to the brace that closes the group being read.
        mutating func text() -> String {
            var text = ""
            while let character = next() {
                if character == "}" { break }
                text += piece(character)
            }
            return text
        }

        /// What one character, and whatever it introduces, stands for.
        mutating func piece(_ character: Character) -> String {
            switch character {
            case "\\": return command()
            case "{": return self.text()
            case "$": return ""
            case "~": return " "
            case "-": return dashes()
            case "`" where peek == "`":
                position += 1
                return "“"
            case "'" where peek == "'":
                position += 1
                return "”"
            default: return String(character)
            }
        }

        mutating func dashes() -> String {
            var count = 1
            while peek == "-" {
                position += 1
                count += 1
            }
            switch count {
            case 2: return "–"
            case 3: return "—"
            default: return String(repeating: "-", count: count)
            }
        }

        /// Reads what follows a backslash.
        mutating func command() -> String {
            guard let first = next() else { return "" }
            guard first.isLetter else {
                let name = String(first)
                if let mark = TeX.accents[name] { return accented(mark) }
                switch first {
                case "\\", ",", ";", " ", "\n", "\r\n": return " "
                case "-": return ""
                default: return name
                }
            }
            var name = String(first)
            while let letter = peek, letter.isLetter {
                name.append(letter)
                position += 1
            }
            if let mark = TeX.accents[name] { return accented(mark) }
            if let symbol = TeX.maths[name] { return symbol }
            // TeX swallows the space that ends a command name.
            while peek?.isWhitespace == true { position += 1 }
            return TeX.symbols[name] ?? ""
        }

        /// Puts a combining mark on the first letter of the argument.
        mutating func accented(_ mark: Unicode.Scalar) -> String {
            while peek?.isWhitespace == true { position += 1 }
            // A closing brace here belongs to the surrounding group, not to the accent.
            guard peek != "}", let character = next() else { return "" }
            var argument = piece(character)
            guard !argument.isEmpty else { return "" }
            var base = String(argument.removeFirst())
            // The dotless letters exist only to carry an accent.
            if base == "ı" { base = "i" }
            if base == "ȷ" { base = "j" }
            base.unicodeScalars.append(mark)
            return base + argument
        }
    }
}
