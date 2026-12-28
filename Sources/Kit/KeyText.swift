/// Keys as the user sees them in menus and the palette. In the settings file they are written as
/// `description` has them.
extension Key {
    private static let signs: [Character: String] = [
        "\r": "↩", "\u{1B}": "esc", " ": "space", "\t": "⇥", "\u{7F}": "⌫", "\u{F728}": "⌦",
        "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→",
        "\u{F729}": "↖", "\u{F72B}": "↘", "\u{F72C}": "⇞", "\u{F72D}": "⇟",
    ]

    /// `gg`, `⌃D` or `⇧⌘Z`.
    public static func shown(_ keys: [Key]) -> String {
        let names = keys.map(\.shown)
        return names.joined(separator: names.contains { $0.count > 1 } ? " " : "")
    }

    /// In the order and with the capitals of the Mac's own menus.
    private var shown: String {
        let sign = Self.signs[character]
        guard !modifiers.isEmpty else { return sign ?? String(character) }
        let isShifted = modifiers.contains(.command) && character.isUppercase
        let marks = [
            (modifiers.contains(.control), "⌃"), (modifiers.contains(.option), "⌥"), (isShifted, "⇧"),
            (modifiers.contains(.command), "⌘"),
        ]
        return marks.filter(\.0).map(\.1).joined() + (sign ?? character.uppercased())
    }
}
