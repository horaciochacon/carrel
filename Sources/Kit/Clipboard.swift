import AppKit

extension NSPasteboard {
    /// Puts a text there instead of what it holds.
    public func setText(_ text: String) {
        clearContents()
        setString(text, forType: .string)
    }
}
