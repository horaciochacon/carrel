import AppKit
import Design

/// Places the three parts of the window, with the palette or a form over them.
///
/// When a side panel comes or goes, the centre takes its new width at once and the panel slides
/// over it. So the page is laid out once, and not for every step of the way.
final class RootView: NSView {
    let left: GroundView
    let centre: NSView
    let right: GroundView
    var overlay: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let overlay {
                overlay.frame = bounds
                addSubview(overlay)
            }
        }
    }

    /// Whether a file is held over the window that can be let go of here.
    var isUnderFile = false {
        didSet {
            guard isUnderFile != oldValue else { return }
            fileRing?.removeFromSuperview()
            fileRing = nil
            guard isUnderFile else { return }
            let ring = FileRing(frame: bounds)
            ring.autoresizingMask = [.width, .height]
            addSubview(ring)
            fileRing = ring
        }
    }
    private var fileRing: FileRing?

    private(set) var showsLeft = true
    private(set) var showsRight = true
    private let leftLine = GroundView(Theme.line)
    private let rightLine = GroundView(Theme.line)

    init(left: GroundView, centre: NSView, right: GroundView) {
        self.left = left
        self.centre = centre
        self.right = right
        super.init(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        wantsLayer = true
        [centre, left, right].forEach(addSubview)
        left.addSubview(leftLine)
        right.addSubview(rightLine)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        place()
    }

    private var leftFrame: NSRect {
        NSRect(x: showsLeft ? 0 : -Metrics.catalogueWidth, y: 0, width: Metrics.catalogueWidth, height: bounds.height)
    }
    private var rightFrame: NSRect {
        NSRect(x: bounds.width - (showsRight ? Metrics.panelWidth : 0), y: 0, width: Metrics.panelWidth, height: bounds.height)
    }

    private func place() {
        left.frame = leftFrame
        right.frame = rightFrame
        placeRest()
    }

    private func placeRest() {
        let (from, to) = (max(0, leftFrame.maxX), min(bounds.width, rightFrame.minX))
        centre.frame = NSRect(x: from, y: 0, width: max(0, to - from), height: bounds.height)
        leftLine.frame = NSRect(x: Metrics.catalogueWidth - 1, y: 0, width: 1, height: bounds.height)
        rightLine.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
        overlay?.frame = bounds
    }

    func show(left showsLeft: Bool, right showsRight: Bool, slides: Bool) {
        let changes: [(GroundView, Bool)] =
            (showsLeft != self.showsLeft ? [(left, showsLeft)] : []) + (showsRight != self.showsRight ? [(right, showsRight)] : [])
        guard !changes.isEmpty else { return }
        self.showsLeft = showsLeft
        self.showsRight = showsRight
        for (panel, isShown) in changes where isShown { panel.isHidden = false }
        guard slides else {
            place()
            for (panel, isShown) in changes { panel.isHidden = !isShown }
            return
        }
        placeRest()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Metrics.slide
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            left.animator().frame = leftFrame
            right.animator().frame = rightFrame
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Out of sight, it must not be found by Tab or VoiceOver either.
                self.left.isHidden = !self.showsLeft
                self.right.isHidden = !self.showsRight
            }
        }
    }
}

/// Around the window while a file is held over it.
private final class FileRing: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), xRadius: 10, yRadius: 10)
        ring.lineWidth = 3
        Theme.link.setStroke()
        ring.stroke()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
