import AppKit

extension NSTextField {
    /// One line of words without a frame, for a field whose ground is drawn by what holds it.
    public func makePlain(font: NSFont) {
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        self.font = font
        textColor = Theme.ink
        // Getting them ready holds up the first letter for a tenth of a second.
        allowsWritingTools = false
        cell?.isScrollable = true
        cell?.wraps = false
    }
}
