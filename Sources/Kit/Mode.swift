/// What a key press means depends on the mode: which list or view has the user's attention and,
/// in the reader, whether they are selecting.
///
/// The set is open: a feature names a mode for its own view, and nothing here has to know it.
public struct Mode: Hashable, Sendable {
    /// As the settings file writes it: one word, in small letters.
    public let name: String

    public init(_ name: String) { self.name = name.lowercased() }

    public static let reader = Mode("reader")
    /// Selecting text in the reader.
    public static let select = Mode("select")
    /// Every list, in the side panels or elsewhere. Its commands act on `Workspace.list`.
    public static let list = Mode("list")
    /// Keys that work everywhere, unless the mode itself uses them for something else.
    public static let any = Mode("any")

    static let builtIn = [reader, select, list, any]
}
