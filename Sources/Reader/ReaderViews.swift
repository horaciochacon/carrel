import AppKit
import Design

/// Holds the pages with what lies over them, and takes the keyboard when the pages do not.
final class ReaderView: NSView {
    weak var controller: ReaderController?

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        controller?.appeared(window != nil)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        controller?.fitPages()
    }

    override func layout() {
        super.layout()
        controller?.arrange(bounds)
    }

    @objc func copy(_ sender: Any?) { controller?.copySelection() }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
}

extension ReaderView: NSUserInterfaceValidations {
    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action != #selector(copy(_:)) || controller?.copiesSelection() ?? false
    }
}

/// Takes some light from the white pages in the dark, which leaves them at 88 percent.
final class DimView: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = isDark ? CGColor(gray: 0, alpha: 0.12) : nil
    }
}

/// A short remark at the foot of the page.
final class HintView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var timer: Task<Void, Never>?
    var text: String { label.stringValue }
    var wantedWidth: CGFloat { label.fittingSize.width + 32 }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 16
        label.font = TypeStyle.ui.font
        label.textColor = Theme.card
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Theme.ink.withAlphaComponent(0.9).cgColor }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let height = label.fittingSize.height
        label.frame = NSRect(x: 16, y: (bounds.height - height) / 2, width: bounds.width - 32, height: height)
    }

    /// Shown whenever there is no other remark, until it is nil.
    var standing: String? {
        didSet {
            guard standing != oldValue else { return }
            timer?.cancel()
            settle()
        }
    }

    private func settle() {
        isHidden = standing == nil
        if let standing { say(standing) }
    }

    func show(_ text: String, for time: Duration) {
        say(text)
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled { self?.settle() }
        }
    }

    private func say(_ text: String) {
        label.stringValue = text
        label.toolTip = text
        isHidden = false
        NSAccessibility.post(
            element: self, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        superview?.needsLayout = true
    }
}
