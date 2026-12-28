import AppKit
import Design

/// The search box: words on a soft ground, with a ring while it has the keyboard.
final class SearchField: NSView {
    let input = Input()
    var delegate: NSTextFieldDelegate? {
        get { input.delegate }
        set { input.delegate = newValue }
    }

    final class Input: NSTextField {
        var isWriting = false { didSet { superview?.needsDisplay = true } }
        override func becomeFirstResponder() -> Bool {
            let does = super.becomeFirstResponder()
            if does { isWriting = true }
            return does
        }
        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            isWriting = false
        }
    }

    init() {
        super.init(frame: .zero)
        input.makePlain(font: TypeStyle.ui.font)
        input.placeholderAttributedString = NSAttributedString(
            string: "Search papers and notes", attributes: [.font: TypeStyle.ui.font, .foregroundColor: Theme.soft])
        input.setAccessibilityLabel("Search papers and notes")
        input.setAccessibilitySubrole(.searchField)
        addSubview(input)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let height = input.intrinsicContentSize.height
        input.frame = NSRect(x: 9, y: ((bounds.height - height) / 2).rounded(), width: bounds.width - 18, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let ground = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 7, yRadius: 7)
        Theme.hover.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Metrics.corner, yRadius: Metrics.corner).fill()
        guard input.isWriting else { return }
        Theme.link.setStroke()
        ground.lineWidth = 2
        ground.stroke()
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(input) }
}
