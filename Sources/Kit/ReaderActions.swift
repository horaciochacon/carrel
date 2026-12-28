/// What the reading keys and other features can ask of the reader on show.
@MainActor public protocol ReaderActions: AnyObject {
    /// Whether text is being selected, which gives the keys another meaning.
    var isSelecting: Bool { get }

    /// Downwards, or upwards when negative.
    func scroll(lines: Int)
    /// Downwards, or upwards when negative.
    func scroll(halfPages: Int)
    func goToStart()
    func goToEnd()
    /// - Parameter number: counted from 1, as the user types it. It may be past the last page.
    func goToPage(_ number: Int)
    /// Asks what to find in this PDF.
    func beginFind()
    /// - Parameter offset: 1 for the next match, -1 for the one before.
    func goToMatch(_ offset: Int)
    /// - Parameter offset: 1 for the next highlight, -1 for the one before.
    func goToHighlight(_ offset: Int)
    /// - Parameter offset: -1 for back to before the last jump, 1 for forward again.
    func goInHistory(_ offset: Int)
    /// Brings a highlight of the PDF on show into sight.
    func reveal(highlight id: String)
}
