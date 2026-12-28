import AppKit

/// Why keys written as text cannot be used.
public struct KeyProblem: Error, Equatable {
    public let why: String
}

/// One key press: the character it types, so that `$` is `$` on any keyboard, plus the
/// modifiers that type nothing. Shift is not kept, since it already shows in the character.
public struct Key: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let command = Modifiers(rawValue: 4)
    }

    public let character: Character
    public let modifiers: Modifiers

    /// Control-D and Control-d are one key, as in Vim. With Command, Shift makes another.
    public init(_ character: Character, _ modifiers: Modifiers = []) {
        let ignoresShift = modifiers.contains(.control) && !modifiers.contains(.command)
        let small = character.lowercased()
        self.character = ignoresShift && small.count == 1 ? Character(small) : character
        self.modifiers = modifiers
    }

    public static let escape = Key("\u{1B}")

    /// The digit it types on its own.
    var digit: Int? { modifiers.isEmpty && character.isASCII ? character.wholeNumberValue : nil }
}

// MARK: As text

extension Key: CustomStringConvertible {
    /// The first name for a character is the one it is written with.
    private static let names: [(name: String, character: Character)] = [
        ("CR", "\r"), ("Return", "\r"), ("Enter", "\r"), ("Esc", "\u{1B}"), ("Escape", "\u{1B}"), ("Space", " "),
        ("Tab", "\t"), ("BS", "\u{7F}"), ("Backspace", "\u{7F}"), ("Del", "\u{F728}"), ("lt", "<"),
        ("Up", "\u{F700}"), ("Down", "\u{F701}"), ("Left", "\u{F702}"), ("Right", "\u{F703}"),
        ("Home", "\u{F729}"), ("End", "\u{F72B}"), ("PageUp", "\u{F72C}"), ("PageDown", "\u{F72D}"),
    ]

    /// As it is written in the settings file: `g`, `<C-d>`, `<D-k>`, `<Esc>`.
    public var description: String {
        let name = Self.names.first { $0.character == character }?.name
        if modifiers.isEmpty, name == nil { return String(character) }
        let marks = [(Modifiers.control, "C-"), (.option, "A-"), (.command, "D-")]
            .filter { modifiers.contains($0.0) }.map(\.1).joined()
        return "<\(marks)\(name ?? String(character))>"
    }

    /// Reads keys pressed one after the other, such as `gg` or `<C-w>l`.
    ///
    /// `C` is Control, `A` or `M` Option and `D` Command. Shift is written by the character it
    /// gives: `<D-Z>` is Shift-Command-Z.
    public static func sequence(_ text: String) throws(KeyProblem) -> [Key] {
        var keys: [Key] = []
        var rest = Substring(text)
        while let first = rest.first {
            // A `<` that opens nothing is the key itself.
            guard first == "<", let match = rest.prefixMatch(of: /<((?:[CADMcadm]-)*)(.[^>]*)>/) else {
                keys.append(Key(first))
                rest.removeFirst()
                continue
            }
            let name = match.2
            guard
                let character = name.count == 1
                    ? name.first : names.first(where: { $0.name.lowercased() == name.lowercased() })?.character
            else { throw KeyProblem(why: "\(match.0) is not a key.") }
            var modifiers: Modifiers = []
            for mark in match.1.lowercased() where mark != "-" {
                modifiers.insert(mark == "c" ? .control : mark == "d" ? .command : .option)
            }
            keys.append(Key(character, modifiers))
            rest.removeFirst(match.0.count)
        }
        if keys.isEmpty { throw KeyProblem(why: "No key is given.") }
        return keys
    }
}

// MARK: As pressed

extension Key {
    /// - Returns: nil when nothing was typed, as by the first press of an accent.
    public init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let typed = Self.only(event.characters)
        // What it types without the modifiers, but with Shift.
        let plain = Self.only(event.charactersIgnoringModifiers)
        let flags = event.modifierFlags
        var modifiers: Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.command) { modifiers.insert(.command) }

        var character: Character?
        if modifiers.isEmpty {
            character = typed
        } else if modifiers == .option {
            // Many keyboards need Option for characters such as } and [. Then it was used up in
            // typing. The signs it gives with letters elsewhere, such as ∆, nobody means to type.
            if let typed, typed != plain, typed.isASCII, let value = typed.asciiValue, value > 0x20, value < 0x7F {
                character = typed
                modifiers = []
            } else {
                character = plain
            }
        } else {
            character = plain
            // Where the letters are not Latin, macOS still types the Latin one for a chord, and
            // for Control the code made from it.
            if plain?.isASCII != true, let value = typed?.asciiValue {
                let isCode = (1...26).contains(value)
                character = Character(Unicode.Scalar(isCode ? value | 0x60 : value))
            }
            // Caps Lock is for typing.
            if flags.contains(.capsLock), !flags.contains(.shift), let letter = character {
                character = Self.only(letter.lowercased())
            }
        }
        guard let character else { return nil }
        // The Enter key of a number pad.
        self.init(character == "\u{3}" ? "\r" : character, modifiers)
    }

    private static func only(_ text: String?) -> Character? { text?.count == 1 ? text?.first : nil }
}
