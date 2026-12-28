/// What the list keys can ask of the list that has the focus, so that one set of commands works
/// in every list.
@MainActor public protocol ListActions: AnyObject {
    /// Moves the selection down, or up when negative, and stops at either end.
    func move(rows: Int)
    func goToStart()
    func goToEnd()
    /// What Return does.
    func openSelected()
}
