import Design
import Kit

/// How wide a page is until the user zooms.
enum PageWidth: Sendable {
    /// From edge to edge.
    case full
    /// With room at the sides, and never so large that the lines get hard to read.
    case comfortable
}

/// What the user can set about reading.
enum ReaderSettings {
    static let width = Setting(
        "reader.width", oneOf: ["full": PageWidth.full, "comfortable": .comfortable], about: "How wide a page opens.")
    static let highlight = Setting(
        "reader.highlight",
        oneOf: ["yellow": 1, "green": 2, "blue": 3, "pink": 4, "purple": 5, "red": 6],
        about: "The colour that Return highlights in, until you use another.")

    static let all = [AnySetting(width), AnySetting(highlight)]
}
