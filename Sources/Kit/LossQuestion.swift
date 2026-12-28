/// A question about losing something. No is always the answer that needs no care.
public struct LossQuestion: Equatable, Sendable {
    /// One short line that ends in a question mark.
    public var title: String
    /// What would be lost, in full. The app shortens it for the screen.
    public var details: String
    /// What the button says that loses it: a verb, such as "Delete".
    public var button: String

    public init(_ title: String, details: String = "", button: String) {
        self.title = title
        self.details = details
        self.button = button
    }
}
