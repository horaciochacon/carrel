import AppKit
import SwiftUI

/// The colours of the app, light and dark. The Mac's setting decides which.
public enum Theme {
    public static let ink = colour(0x1C1E21, 0xE6EDF3)
    /// Second in line: titles in rows, quotes, authors.
    public static let soft = colour(0x5E646B, 0x9DA7B1)
    /// Third: headings of lists, what is not chosen. Readable on `side` and `card`; on the
    /// darker `hover` and `on`, use `soft`.
    public static let faint = colour(0x6A7077, 0x7D8691)
    public static let line = colour(0xE2E4E7, 0x2A3038)
    /// Behind the catalogue and the tabs.
    public static let side = colour(0xF3F4F6, 0x0D1117)
    /// Behind the pages.
    public static let desk = colour(0xE9EBEE, 0x090C10)
    /// The strip and the right panel.
    public static let card = colour(0xFFFFFF, 0x12171E)
    /// The current tab, which in the dark has to stand out from the row of tabs.
    public static let tab = colour(0xFFFFFF, 0x222A34)
    public static let hover = colour(0xE8EAED, 0x1A2028)
    /// Around a few to choose from, where the chosen one has the ground of `tab`. In the dark that
    /// needs a ground darker than `card`.
    public static let well = colour(0xE8EAED, 0x090C10)
    /// Behind what is chosen.
    public static let on = colour(0xDFE3E8, 0x232B35)
    /// Links, and the ring around what has the keyboard.
    public static let link = colour(0x2358B0, 0x79B0FF)
    public static let warning = colour(0x9A5B00, 0xE3B341)

    /// The numbers of the colours of highlights.
    public static let markNumbers = 1...marks.count

    /// The colours of highlights, by their number.
    public static func mark(_ number: Int) -> NSColor {
        marks.indices.contains(number - 1) ? marks[number - 1].colour : marks[0].colour
    }

    public static func markName(_ number: Int) -> String {
        marks.indices.contains(number - 1) ? marks[number - 1].name : marks[0].name
    }

    private static let marks: [(name: String, colour: NSColor)] = [
        ("Yellow", hex(0xFFD400)), ("Green", hex(0x5FB236)), ("Blue", hex(0x2EA8E5)), ("Pink", hex(0xE56EEE)),
        ("Purple", hex(0xA28AE5)), ("Red", hex(0xFF6666)),
    ]

    static func colour(_ light: Int, _ dark: Int) -> NSColor {
        let (light, dark) = (hex(light), hex(dark))
        return NSColor(name: nil) { look in
            look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    private static func hex(_ value: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    /// `Color.theme(Theme.ink)`, or shorter where a style is expected.
    public static func theme(_ colour: NSColor) -> Color { Color(nsColor: colour) }
}

/// Sizes that more than one part of the window has to agree on.
public enum Metrics {
    public static let catalogueWidth: CGFloat = 236
    public static let panelWidth: CGFloat = 300
    /// The row with the window's buttons and the tabs.
    public static let topBar: CGFloat = 46
    public static let strip: CGFloat = 42
    public static let corner: CGFloat = 8
    /// How long a side panel takes to slide.
    public static let slide: TimeInterval = 0.18
}
