import AppKit
import Design

/// A window that offers every key press to the commands first, unless the user is typing.
final class AppWindow: NSWindow {
    /// - Returns: whether the key was taken.
    var takesKey: (NSEvent) -> Bool = { _ in false }
    /// The same for a chord with Command, which the Mac tries on windows before the menus.
    var takesChord: (NSEvent) -> Bool = { _ in false }
    var clicked: () -> Void = {}
    var responderChanged: () -> Void = {}
    /// Files let go of anywhere on the window, and where.
    var dropped: ([URL], NSPoint) -> Void = { _, _ in }
    /// Whether files are held over it that it would take.
    var heldOver: (Bool) -> Void = { _ in }
    /// Whether it takes files now.
    var takesFiles: () -> Bool = { false }

    /// While the last words are being saved before the library or the app is left, since what is typed
    /// then would come too late. Those keys go nowhere: should the user stay, the place they were
    /// meant for is gone, and they would be commands.
    var holdsKeys = false

    /// A key that was pressed before that, and has waited for its place.
    func sendWaiting(_ key: NSEvent) {
        let holds = holdsKeys
        holdsKeys = false
        defer { holdsKeys = holds }
        sendEvent(key)
    }

    /// How far the window's own buttons stand from the left.
    private static let buttonsFrom: CGFloat = 18

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Carrel"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        backgroundColor = Theme.side
        minSize = NSSize(width: 860, height: 540)
        // ARC owns the window, so AppKit must not release it a second time on close.
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        collectionBehavior.insert(.fullScreenPrimary)
        registerForDraggedTypes([.fileURL])
    }

    // MARK: Files dropped on it

    private func files(_ sender: any NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    // A window answers these without saying in its type that it does.
    @objc func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let takes = takesFiles() && !files(sender).isEmpty
        heldOver(takes)
        return takes ? .copy : []
    }

    @objc func draggingExited(_ sender: (any NSDraggingInfo)?) { heldOver(false) }
    @objc func draggingEnded(_ sender: any NSDraggingInfo) { heldOver(false) }

    @objc func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        heldOver(false)
        let files = files(sender)
        guard takesFiles(), !files.isEmpty else { return false }
        dropped(files, sender.draggingLocation)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown where holdsKeys, .leftMouseDown where holdsKeys, .rightMouseDown where holdsKeys: return
        case .keyDown where takesKey(event): return
        case .leftMouseDown, .rightMouseDown: clicked()
        default: break
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        event.type == .keyDown && (holdsKeys || takesChord(event)) || super.performKeyEquivalent(with: event)
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let does = super.makeFirstResponder(responder)
        if does { responderChanged() }
        return does
    }

    /// A key that means nothing here is no reason to beep.
    override func noResponder(for selector: Selector) {
        if selector != #selector(NSResponder.keyDown(with:)) { super.noResponder(for: selector) }
    }

    private var follows: [NSView] = []
    private var isPlacing = false
    private var buttonStep: CGFloat?

    /// The Mac moves the buttons back whenever it lays out the title bar again.
    private func keepInPlace(_ views: [NSView]) {
        guard follows != views else { return }
        let center = NotificationCenter.default
        follows.forEach { center.removeObserver(self, name: NSView.frameDidChangeNotification, object: $0) }
        follows = views
        for view in views {
            view.postsFrameChangedNotifications = true
            center.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: view)
        }
    }

    @objc private func moved() { if !isPlacing { placeButtons() } }

    /// In the middle of the row that also holds the tabs.
    func placeButtons() {
        let buttons = [ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
        guard !styleMask.contains(.fullScreen), let first = buttons.first, let bar = first.superview, let holder = bar.superview
        else { return }
        isPlacing = true
        defer { isPlacing = false }
        keepInPlace([holder] + buttons)
        let height = Metrics.topBar
        let place = NSRect(x: 0, y: frame.height - height, width: frame.width, height: height)
        if holder.frame != place { holder.frame = place }
        // Asked only once, since later the Mac may be in the middle of moving them.
        let step = buttonStep ?? (buttons.count > 1 ? buttons[1].frame.minX - first.frame.minX : 20)
        buttonStep = step
        for (number, button) in buttons.enumerated() {
            let y = ((bar.bounds.height - button.frame.height) / 2).rounded()
            button.setFrameOrigin(NSPoint(x: Self.buttonsFrom + CGFloat(number) * step, y: y))
        }
    }
}
