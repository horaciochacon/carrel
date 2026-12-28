import Foundation

/// Turns character references in a title, such as `&amp;`, into what they stand for. Every numeric one
/// is read; of the named ones, those for Latin-1, Greek, punctuation and common maths, which
/// is what registry records hold. Any other name is left as written.
enum HTMLEntities {
    static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = text[...]
        while let match = rest.firstMatch(of: /&(#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[^\t\n\f <&#;]{1,32};?)/) {
            result += rest[..<match.range.lowerBound]
            result += expansion(of: match.1)
            rest = rest[match.range.upperBound...]
        }
        return result + rest
    }

    /// What `&reference` stands for.
    private static func expansion(of reference: Substring) -> String {
        if reference.hasPrefix("#") {
            var digits = reference.dropFirst()
            if digits.last == ";" { digits = digits.dropLast() }
            let isHex = digits.first == "x" || digits.first == "X"
            return character(isHex ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits))
        }
        let name = String(reference)
        if name.hasSuffix(";"), let found = named[String(name.dropLast())] { return found }
        // HTML lets the old names go without their semicolon, even run into what follows.
        for length in stride(from: name.count, through: 2, by: -1) {
            let prefix = String(name.prefix(length))
            if semicolonOptional.contains(prefix), let found = named[prefix] {
                return found + name.dropFirst(length)
            }
        }
        return "&" + name
    }

    /// HTML's rules for a numbered character; nil is a number too long to read.
    private static func character(_ number: UInt32?) -> String {
        guard let number, number != 0, let scalar = Unicode.Scalar(number) else { return "\u{FFFD}" }
        switch number {
        // Read as Windows-1252, which is what the pages that wrote them meant.
        case 0x80...0x9F: return String(bytes: [UInt8(number)], encoding: .windowsCP1252) ?? String(scalar)
        // Control characters and noncharacters are dropped.
        case 0x01...0x08, 0x0B, 0x0E...0x1F, 0x7F, 0xFDD0...0xFDEF: return ""
        default: return number & 0xFFFE == 0xFFFE ? "" : String(scalar)
        }
    }

    /// U+00A0 to U+00FF, in order.
    private static let latin1 = """
        nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 \
        acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde \
        Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute \
        Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde \
        auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute \
        ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml
        """.split(separator: " ").map(String.init)

    private static let semicolonOptional = Set(latin1 + ["amp", "AMP", "lt", "LT", "gt", "GT", "quot", "QUOT", "COPY", "REG"])

    private static let named: [String: String] = {
        var named = [
            "amp": "&", "AMP": "&", "lt": "<", "LT": "<", "gt": ">", "GT": ">", "quot": "\"", "QUOT": "\"",
            "apos": "'", "COPY": "©", "REG": "®", "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š",
            "Yuml": "Ÿ", "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}",
            "zwj": "\u{200D}", "lrm": "\u{200E}", "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’",
            "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„", "lsaquo": "‹", "rsaquo": "›",
            "dagger": "†", "Dagger": "‡", "bull": "•", "hellip": "…", "permil": "‰", "prime": "′",
            "Prime": "″", "euro": "€", "trade": "™", "larr": "←", "uarr": "↑", "rarr": "→", "darr": "↓",
            "harr": "↔", "minus": "−", "lowast": "∗", "radic": "√", "prop": "∝", "infin": "∞",
            "asymp": "≈", "ap": "≈", "approx": "≈", "ne": "≠", "equiv": "≡", "le": "≤", "ge": "≥",
            "sim": "∼", "sdot": "⋅", "circ": "ˆ", "tilde": "˜", "fnof": "ƒ", "plusmn": "±", "sigmaf": "ς",
        ]
        for (offset, name) in latin1.enumerated() {
            named[name] = character(UInt32(0xA0 + offset))
        }
        // Greek in alphabet order; the gaps in the code pages are the final sigma.
        let greek =
            "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho - "
            + "sigma tau upsilon phi chi psi omega"
        for (offset, name) in greek.split(separator: " ").enumerated() where name != "-" {
            named[String(name)] = character(UInt32(0x3B1 + offset))
            named[name.prefix(1).uppercased() + name.dropFirst()] = character(UInt32(0x391 + offset))
        }
        return named
    }()
}
