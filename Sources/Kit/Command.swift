/// A named action. Keys, menus and the palette all come from the commands that features register.
@MainActor public struct Command {
    /// What the settings file calls it; a single word such as `scroll-down`.
    public let id: String
    public let title: String
    public let mode: Mode
    /// The usual keys, written as `gg` or `<C-d>`; the user's own go before them.
    public let keys: [String]
    /// Modes where its keys do nothing, but for chords with Command: a letter that is harmless
    /// elsewhere can be a slip there.
    public let exceptIn: Set<Mode>
    /// The menu it stands in; nil for the one named after its mode.
    public let menu: String?
    /// Where the palette puts it while nothing is typed.
    public enum Standing: Int, Sendable {
        /// What one does with a paper, such as finding in it.
        case first
        case usual
        /// Plain movements, which nobody runs from there: scrolling, the next word, the next row.
        case last
    }
    public let standing: Standing
    /// Whether it makes sense right now. The palette leaves it out otherwise.
    public var isAvailable: @MainActor (Workspace) -> Bool
    /// Gets the count typed before the keys, as in `5j`.
    public var run: @MainActor (Workspace, Int?) -> Void

    public init(
        id: String, title: String, mode: Mode = .any, keys: [String] = [], exceptIn: Set<Mode> = [], menu: String? = nil,
        standing: Standing = .usual,
        isAvailable: @escaping @MainActor (Workspace) -> Bool = { _ in true },
        run: @escaping @MainActor (Workspace, Int?) -> Void
    ) {
        self.id = id
        self.title = title
        self.mode = mode
        self.keys = keys
        self.exceptIn = exceptIn
        self.menu = menu
        self.standing = standing
        self.isAvailable = isAvailable
        self.run = run
    }
}
