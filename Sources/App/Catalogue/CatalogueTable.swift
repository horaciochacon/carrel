import AppKit
import Design

final class CatalogueTable: NSTableView {
    var keyboardChanged: () -> Void = {}
    var wheelClicked: (Int) -> Void = { _ in }
    /// Where the wheel went down, since only letting go over the same row counts.
    private var wheelRow: Int?
    var menuAtRow: (Int) -> NSMenu? = { _ in nil }
    private var hovered: CatalogueRowGround? {
        didSet {
            guard hovered !== oldValue else { return }
            oldValue?.isHovered = false
            hovered?.isHovered = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let column = NSTableColumn(identifier: .init("paper"))
        column.width = Metrics.catalogueWidth - 1
        column.resizingMask = []
        addTableColumn(column)
        headerView = nil
        style = .plain
        intercellSpacing = .zero
        backgroundColor = .clear
        selectionHighlightStyle = .none
        focusRingType = .none
        allowsTypeSelect = false
        rowSizeStyle = .custom
        columnAutoresizingStyle = .noColumnAutoresizing
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func mouseMoved(with event: NSEvent) {
        let row = row(under: event)
        hovered = row < 0 ? nil : rowView(atRow: row, makeIfNecessary: false) as? CatalogueRowGround
    }
    private func row(under event: NSEvent) -> Int { row(at: convert(event.locationInWindow, from: nil)) }
    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 { wheelRow = row(under: event) } else { super.otherMouseDown(with: event) }
    }
    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { return super.otherMouseUp(with: event) }
        if let row = wheelRow, row >= 0, row == self.row(under: event) { wheelClicked(row) }
        wheelRow = nil
    }
    override func menu(for event: NSEvent) -> NSMenu? { menuAtRow(row(under: event)) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func becomeFirstResponder() -> Bool {
        // The window says that the table has the keyboard only after this.
        defer { DispatchQueue.main.async { [weak self] in self?.keyboardChanged() } }
        return super.becomeFirstResponder()
    }
    override func resignFirstResponder() -> Bool {
        defer { DispatchQueue.main.async { [weak self] in self?.keyboardChanged() } }
        return super.resignFirstResponder()
    }
}
