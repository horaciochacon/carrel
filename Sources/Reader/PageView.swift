import AppKit
import Design
import Kit
import PDFKit

/// What the user does on the pages with the mouse.
@MainActor protocol PageViewDelegate: AnyObject {
    /// The button went down, before anything comes of it.
    func pressed()
    /// A click that selected nothing.
    func clicked(at point: CGPoint, on page: PDFPage)
    /// Something is selected now, by a drag or a double click.
    func selected()
    func drew(_ area: CGRect, on page: PDFPage)
    /// - Parameter area: nil when the drawing is over.
    func isDrawing(_ area: CGRect?, on page: PDFPage)
    func follow(_ destination: PDFDestination)
    func open(_ link: URL)
    func menu(at point: CGPoint, on page: PDFPage) -> NSMenu?
    func copySelection()
    func copiesSelection() -> Bool
    func scrolled()
    func shownPagesChanged()
}

/// The pages of one PDF, one under the other.
final class PageView: PDFView {
    weak var actions: (any PageViewDelegate)?

    /// Whether the user chose a size, by a pinch or a key. Until then `width` says how wide a page is.
    private(set) var isZoomed = false
    var width: PageWidth {
        didSet { if width != oldValue, !isZoomed { zoom(nil) } }
    }
    private var isFitting = false
    private var hasFollowed = false
    /// The width of most pages.
    private var pageWidth: CGFloat = 0

    init(document: PDFDocument, overlays: any PDFPageOverlayViewProvider, width: PageWidth) {
        self.width = width
        super.init(frame: NSRect(x: 0, y: 0, width: 744, height: 700))
        displayMode = .singlePageContinuous
        displaysPageBreaks = true
        pageBreakMargins = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        pageShadowsEnabled = false
        backgroundColor = Theme.desk
        minScaleFactor = 0.25
        maxScaleFactor = 6
        // The app gives dropped files a meaning of its own.
        acceptsDraggedFiles = false
        unregisterDraggedTypes()
        pageOverlayViewProvider = overlays
        stopAnalysis()
        pageWidth = Self.usualWidth(of: document)
        self.document = document
        fit()
        guard let clip else { return }
        clip.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: clip)
        center.addObserver(self, selector: #selector(scaleChanged), name: .PDFViewScaleChanged, object: self)
        center.addObserver(self, selector: #selector(pagesChanged), name: .PDFViewVisiblePagesChanged, object: self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    private var clip: NSClipView? { documentView?.enclosingScrollView?.contentView }

    // MARK: Size

    /// Wide tables among upright pages must not make all the others small.
    private static func usualWidth(of document: PDFDocument) -> CGFloat {
        let step = max(1, document.pageCount / 12)
        var widths: [Int: [CGFloat]] = [:]
        for number in stride(from: 0, to: document.pageCount, by: step) {
            if let width = document.page(at: number)?.shownSize.width { widths[Int(width.rounded()), default: []].append(width) }
        }
        // To the last fraction, or the page could be pushed sideways by a hair.
        return widths.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.value.max() ?? 595
    }

    override func setFrameSize(_ size: NSSize) {
        let old = frame.size
        guard size != old, document != nil else { return super.setFrameSize(size) }
        // Without a size there is no place to come back to.
        guard size.width > 0, size.height > 0 else { return }
        let place = position()
        super.setFrameSize(size)
        guard size.width != old.width else { return }
        if !isZoomed { fit() }
        if let place { go(to: place) }
    }

    private func fit() {
        // Where the Mac always shows scroll bars, one takes a part of the width.
        let room = min(frame.width, clip?.frame.width ?? frame.width)
        guard pageWidth > 0, room > 0 else { return }
        let scale =
            switch width {
            case .full: room / pageWidth
            case .comfortable: min((room - 52) / pageWidth, 1.5)
            }
        setScale(min(max(scale, minScaleFactor), maxScaleFactor))
    }

    private func setScale(_ scale: CGFloat) {
        isFitting = true
        scaleFactor = scale
        layoutDocumentView()
        isFitting = false
    }

    /// - Parameter steps: larger, or smaller when negative; nil for the width of the window again.
    func zoom(_ steps: Int?) {
        endSlide()
        let place = position()
        isZoomed = steps != nil
        if let steps { setScale(min(max(scaleFactor * pow(1.15, CGFloat(steps)), minScaleFactor), maxScaleFactor)) } else { fit() }
        if let place { go(to: place) }
    }

    @objc private func scaleChanged() {
        if !isFitting { isZoomed = true }
        actions?.scrolled()
    }

    // MARK: Place

    @objc private func boundsChanged() { actions?.scrolled() }
    @objc private func pagesChanged() { actions?.shownPagesChanged() }

    /// The page the user is on, and what is at the top of the window as seen from that page.
    func position() -> PagePosition? {
        guard let document, bounds.height > 0 else { return nil }
        // Not the page at the very top, of which there may only be the last line to see.
        let point = isAtEnd ? NSPoint(x: bounds.midX, y: bounds.minY + 12) : NSPoint(x: bounds.midX, y: bounds.maxY - bounds.height / 4)
        guard let page = page(for: point, nearest: true) else { return nil }
        let y = convert(NSPoint(x: bounds.midX, y: bounds.maxY), to: page).y
        // Across a page that lies on its side, the height says nothing about the place.
        return PagePosition(page: document.index(for: page), y: page.isSideways || !y.isFinite ? nil : Double(y))
    }

    private var isAtEnd: Bool {
        guard let clip, let documentView else { return false }
        return clip.bounds.height < documentView.bounds.height && clip.bounds.minY <= documentView.bounds.minY + 1
    }

    /// - Parameter room: how far below the top of the window the place comes.
    func go(to position: PagePosition, room: CGFloat = 0) {
        guard let document, document.pageCount > 0 else { return }
        endSlide()
        let number = min(max(position.page, 0), document.pageCount - 1)
        guard let page = document.page(at: number) else { return }
        let whole = convert(page.bounds(for: displayBox), from: page)
        var top = whole.maxY + pageBreakMargins.top * scaleFactor
        if number == position.page, let y = position.y, y.isFinite, !page.isSideways {
            top = convert(CGPoint(x: 0, y: y), from: page).y
        }
        move(by: top + room - bounds.maxY)
    }

    func goToStart() { go(to: PagePosition(page: 0)) }
    func goToEnd() {
        endSlide()
        if let documentView { scroll(to: documentView.bounds.minY - 1, slides: false) }
    }

    /// Brings a part of a page into sight, a third of the way down, unless all of it can be seen already.
    func reveal(_ area: CGRect, on page: PDFPage) {
        endSlide()
        let place = convert(area, from: page)
        if place.maxY <= bounds.maxY - 8, place.minY >= bounds.minY + 8 { return }
        move(by: place.maxY - (bounds.maxY - bounds.height / 3))
    }

    /// Whether some of it can be seen.
    func isInSight(_ area: CGRect, on page: PDFPage) -> Bool {
        convert(area, from: page).intersects(bounds.insetBy(dx: 0, dy: min(4, bounds.height / 4)))
    }

    /// Follows the moving end of a selection, line by line.
    func follow(_ area: CGRect, on page: PDFPage) {
        endSlide()
        let place = convert(area, from: page), edge = min(60, bounds.height / 6)
        if place.maxY > bounds.maxY - edge {
            move(by: place.maxY - (bounds.maxY - edge))
        } else if place.minY < bounds.minY + edge {
            move(by: place.minY - (bounds.minY + edge))
        }
    }

    /// Upwards, in points of the window.
    func move(by distance: CGFloat, slides: Bool = false) {
        guard let clip else { return }
        if !slides { endSlide() }
        let start = goal?.y ?? clip.bounds.minY
        scroll(to: start + distance / scaleFactor, slides: slides)
    }

    /// For tests, whose window is on no screen.
    var slidesUnseen = false

    /// Where a slide is going, so that another key press goes on from there.
    private var goal: NSPoint?

    /// Goes at once to where a slide is going. What the user does next begins there, however fast it comes.
    func endSlide() {
        guard let goal, let clip else { return }
        self.goal = nil
        // An animation without length takes the place of the one under way.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            clip.animator().setBoundsOrigin(goal)
        }
        clip.setBoundsOrigin(goal)
        clip.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    private func scroll(to y: CGFloat, slides: Bool) {
        guard let clip, let scroller = clip.enclosingScrollView else { return }
        var place = clip.bounds
        place.origin.y = y
        let origin = clip.constrainBoundsRect(place).origin
        readAnnotations(before: origin.y)
        let isSeen = slidesUnseen || window?.occlusionState.contains(.visible) ?? false
        guard slides, isSeen, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            clip.scroll(to: origin)
            scroller.reflectScrolledClipView(clip)
            return
        }
        goal = origin
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            clip.animator().setBoundsOrigin(origin)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.goal == origin else { return }
                self.goal = nil
                scroller.reflectScrolledClipView(clip)
            }
        }
    }

    /// Has the pages read their annotations that come into sight, and one more on each side, since
    /// PDFKit makes views for those too.
    private func readAnnotations(before y: CGFloat) {
        guard let clip, let document else { return }
        let distance = (y - clip.bounds.minY) * scaleFactor
        let ends = [bounds.maxY, bounds.minY].compactMap { edge in
            page(for: NSPoint(x: bounds.midX, y: edge + distance), nearest: true).map(document.index(for:))
        }
        guard let first = ends.min(), let last = ends.max() else { return }
        for number in max(0, first - 1)...min(document.pageCount - 1, last + 1) { (document.page(at: number) as? ReadingPage)?.readFirst() }
    }

    // MARK: The mouse

    /// In the colour of a selection made with the keys, also while the mouse is still moving.
    override func setCurrentSelection(_ selection: PDFSelection?, animate: Bool) {
        selection?.color = PageOverlay.selection
        super.setCurrentSelection(selection, animate: animate)
    }

    override var currentSelection: PDFSelection? {
        get { super.currentSelection }
        set {
            newValue?.color = PageOverlay.selection
            super.currentSelection = newValue
        }
    }

    /// PDFKit stays in here until the button is up again.
    override func mouseDown(with event: NSEvent) {
        endSlide()
        actions?.pressed()
        let place = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.option) { return draw(from: place) }
        hasFollowed = false
        super.mouseDown(with: event)
        if hasFollowed { return }
        if let chosen = currentSelection, chosen.string?.contains(where: { !$0.isWhitespace }) == true {
            actions?.selected()
        } else if let page = page(for: place, nearest: false) {
            actions?.clicked(at: convert(place, to: page), on: page)
        }
    }

    private func draw(from start: NSPoint) {
        guard let window, let page = page(for: start, nearest: true) else { return }
        let from = convert(start, to: page)
        var area = CGRect.zero
        while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) {
            if event.type == .keyDown {
                // Escape, or any other key, calls it off.
                area = .zero
                break
            }
            let to = convert(convert(event.locationInWindow, from: nil), to: page)
            area = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
                .intersection(page.bounds(for: displayBox))
            if event.type == .leftMouseUp { break }
            actions?.isDrawing(area, on: page)
        }
        actions?.isDrawing(nil, on: page)
        if !area.isNull, min(area.width, area.height) * scaleFactor > 5 { actions?.drew(area, on: page) }
    }

    /// PDFKit's own menu could change what is on the page.
    override func menu(for event: NSEvent) -> NSMenu? {
        let place = convert(event.locationInWindow, from: nil)
        guard let page = page(for: place, nearest: true) else { return nil }
        return actions?.menu(at: convert(place, to: page), on: page)
    }

    // MARK: Links

    override func perform(_ action: PDFAction) {
        hasFollowed = true
        switch action {
        case let action as PDFActionGoTo: actions?.follow(action.destination)
        case let action as PDFActionURL: if let link = action.url { actions?.open(link) }
        // Turning pages is harmless. Anything else would start a program or open a file.
        case let action as PDFActionNamed: super.perform(action)
        default: break
        }
    }

    override func go(to destination: PDFDestination) {
        hasFollowed = true
        actions?.follow(destination)
    }

    // MARK: Copying

    override func copy(_ sender: Any?) { actions?.copySelection() }

    /// The page at hand. All of a long PDF would hold up the app for seconds.
    override func selectAll(_ sender: Any?) {
        guard let place = position(), let page = document?.page(at: place.page) else { return }
        actions?.pressed()
        setCurrentSelection(page.selection(for: page.bounds(for: displayBox)), animate: false)
        if currentSelection != nil { actions?.selected() }
    }
}

extension PageView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(copy(_:)) || actions?.copiesSelection() ?? false
    }
}

extension PDFView {
    /// PDFKit looks for forms, and for words in pictures, on every page that comes into sight. That keeps
    /// a processor busy while the user reads, and holds a closed PDF with all its pages until it is done.
    /// Only VoiceOver uses what it finds, to read scans aloud, so it goes on in PDFs opened with that. There
    /// is no public switch. Without this one it would go on everywhere.
    func stopAnalysis() {
        guard !NSWorkspace.shared.isVoiceOverEnabled, responds(to: Selector(("setDocumentAnalysisEnabled:"))) else { return }
        setValue(false, forKey: "documentAnalysisEnabled")
    }
}

extension PDFPage {
    var isSideways: Bool { rotation % 180 != 0 }

    /// As it is seen, turned and cut.
    var shownSize: CGSize {
        let size = bounds(for: .cropBox).size
        return isSideways ? CGSize(width: size.height, height: size.width) : size
    }
}
