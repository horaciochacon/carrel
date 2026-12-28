import AppKit
import Design

/// The small field over the page that asks what to find.
final class FindBar: NSView, NSTextFieldDelegate {
    let field: NSTextField = FindField()
    private let count = NSTextField(labelWithString: "")
    private let ground = NSView()

    var typed: (String) -> Void = { _ in }
    /// Return: go on reading at this match.
    var agreed: () -> Void = {}
    var closed: () -> Void = {}
    /// The keyboard has come to the field, by a key or a click.
    var entered: () -> Void = {}
    /// And has left it, in whatever way.
    var left: () -> Void = {}
    /// 1 for the next match, -1 for the one before.
    var stepped: (Int) -> Void = { _ in }

    static let size = NSSize(width: 320, height: 36)

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        ground.wantsLayer = true
        ground.layer?.cornerRadius = 9
        ground.layer?.borderWidth = 1
        addSubview(ground)

        field.makePlain(font: TypeStyle.ui.font)
        field.placeholderAttributedString = NSAttributedString(
            string: "Find in this PDF", attributes: [.font: TypeStyle.ui.font, .foregroundColor: Theme.faint])
        field.delegate = self
        (field as? FindField)?.entered = { [weak self] in self?.entered() }
        field.setAccessibilityLabel("Find in this PDF")
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        count.alignment = .right
        count.textColor = Theme.soft
        let previous = button("chevron.up", "Previous Match", #selector(goBack))
        let next = button("chevron.down", "Next Match", #selector(goOn))
        let close = button("xmark", "Close Find", #selector(end))
        for view in [field, count, previous, next, close] { ground.addSubview(view) }
        let height = Self.size.height
        ground.frame = bounds
        close.frame = NSRect(x: 288, y: 5, width: 26, height: 26)
        next.frame = NSRect(x: 262, y: 5, width: 26, height: 26)
        previous.frame = NSRect(x: 238, y: 5, width: 26, height: 26)
        count.frame = NSRect(x: 142, y: (height - 16) / 2, width: 92, height: 16)
        field.frame = NSRect(x: 12, y: (height - 17) / 2, width: 134, height: 17)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Find")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    private func button(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let image =
            NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.isBordered = false
        button.contentTintColor = Theme.soft
        button.toolTip = label
        button.refusesFirstResponder = true
        button.setAccessibilityLabel(label)
        return button
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        ground.layer?.backgroundColor = Theme.card.cgColor
        ground.layer?.borderColor = Theme.line.cgColor
    }

    /// - Parameter isWarning: when nothing was found.
    func show(_ text: String, isWarning: Bool = false) {
        guard count.stringValue != text else { return }
        count.stringValue = text
        count.textColor = isWarning ? Theme.warning : Theme.soft
    }
    var shownCount: String { count.stringValue }

    /// Clicks between the buttons must not reach the page.
    override func mouseDown(with event: NSEvent) {}

    @objc private func goBack() { stepped(-1) }
    @objc private func goOn() { stepped(1) }
    @objc private func end() { closed() }

    func controlTextDidEndEditing(_ notification: Notification) { left() }
    func controlTextDidChange(_ notification: Notification) { typed(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(insertNewline(_:)): agreed()
        case #selector(cancelOperation(_:)): closed()
        case #selector(moveDown(_:)): stepped(1)
        case #selector(moveUp(_:)): stepped(-1)
        default: return false
        }
        return true
    }
}

private final class FindField: NSTextField {
    var entered: () -> Void = {}

    override func becomeFirstResponder() -> Bool {
        let becomes = super.becomeFirstResponder()
        if becomes { entered() }
        return becomes
    }
}
