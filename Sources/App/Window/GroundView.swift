import AppKit

/// A view of one colour that places what is in it by hand, from the top.
class GroundView: NSView {
    var arrange: (NSRect) -> Void = { _ in }
    private let ground: NSColor

    init(_ ground: NSColor) {
        self.ground = ground
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = ground.cgColor }
    override func layout() {
        super.layout()
        arrange(bounds)
    }
}

/// One of the three places the keyboard can be. It takes the keys itself when nothing in it does.
final class Region: GroundView {
    override var acceptsFirstResponder: Bool { true }
}
