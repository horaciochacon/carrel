/// One line of a list that the user chooses from.
public struct Choice: Equatable, Sendable {
    public var title: String
    /// How far it is indented: 0 for the outermost.
    public var level: Int
    /// A word or two at the end of the line, such as a page number.
    public var note: String?

    public init(_ title: String, level: Int = 0, note: String? = nil) {
        self.title = title
        self.level = level
        self.note = note
    }
}

/// A list that a feature lets the user choose from, in the palette's box: typing narrows it, Return
/// takes one, Escape none.
@MainActor public struct Choices {
    /// Above the list, such as "Sections".
    public let heading: String
    /// In the field before anything is typed.
    public let prompt: String
    /// Said when the list turns out to be empty.
    public let none: String
    /// The box is there at once, and the list when it has been read.
    public let list: @MainActor () async -> [Choice]
    /// Gets the place in the list of the one that was chosen.
    public let choose: @MainActor (Int) -> Void

    public init(
        heading: String, prompt: String, none: String, list: @escaping @MainActor () async -> [Choice],
        choose: @escaping @MainActor (Int) -> Void
    ) {
        self.heading = heading
        self.prompt = prompt
        self.none = none
        self.list = list
        self.choose = choose
    }
}
