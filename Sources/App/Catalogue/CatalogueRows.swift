import AppKit
import Design
import Library

/// The ground of a row: under the pointer, chosen, or with the keyboard.
final class CatalogueRowGround: NSTableRowView {
    var isCurrent = false { didSet { if isCurrent != oldValue { needsDisplay = true } } }
    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    var hasKeyboard = false { didSet { if hasKeyboard != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override func drawBackground(in dirtyRect: NSRect) {
        let box = bounds.insetBy(dx: 8, dy: 0)
        if isCurrent || isHovered {
            (isCurrent ? Theme.on : Theme.hover).setFill()
            NSBezierPath(roundedRect: box, xRadius: Metrics.corner, yRadius: Metrics.corner).fill()
        }
        if hasKeyboard {
            Theme.link.setStroke()
            let ring = NSBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), xRadius: Metrics.corner - 1, yRadius: Metrics.corner - 1)
            ring.lineWidth = 2
            ring.stroke()
        }
    }
    override func drawSelection(in dirtyRect: NSRect) {}
}

/// Authors and year, then the title in two lines. It draws its words itself, which is quicker
/// than laying out labels while the list flies by.
final class PaperCell: NSView {
    private static let side: CGFloat = 18
    private static let above: CGFloat = 8
    /// The width that words have.
    static let textWidth = Metrics.catalogueWidth - 1 - 2 * side

    private var authors = NSAttributedString()
    private var year = NSAttributedString()
    private var title = NSAttributedString()
    private var tags: [Tag] = []
    /// What tags add to a row, always one line.
    static let tagHeight: CGFloat = 21

    override var isFlipped: Bool { true }

    /// What a click on the row does, for VoiceOver.
    var press: () -> Void = {}
    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }

    /// - Parameter title: as `shortened` gives it.
    func show(_ summary: Catalogue.Summary?, title shown: String, key: String, isOpen: Bool, tags: [Tag] = []) {
        self.tags = tags
        let names = summary?.shortAuthors ?? ""
        authors = NSAttributedString(
            string: names.isEmpty ? key : names, attributes: TypeStyle.uiStrong.attributes(Theme.ink, truncating: true))
        year = NSAttributedString(string: summary?.year.map { " \($0)" } ?? "", attributes: TypeStyle.ui.attributes(Theme.soft))
        title = NSAttributedString(string: shown, attributes: Self.titleAttributes)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(
            "\(authors.string)\(year.string), \(summary?.title ?? "")\(isOpen ? ", open" : "")\(tags.isEmpty ? "" : ", tags: " + tags.map(\.value).joined(separator: ", "))"
        )
        toolTip = summary?.title
        needsDisplay = true
    }

    private static let titleAttributes = TypeStyle.rowTitle.attributes(Theme.soft)

    static func shortened(_ title: String) -> String { TypeStyle.rowTitle.fitted(title, width: textWidth, lines: 2) }

    static func height(of title: String) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: TypeStyle.rowTitle.font]))
        let isShort = CTLineGetTypographicBounds(line, nil, nil, nil) <= textWidth
        let lines: CGFloat = title.isEmpty ? 0 : isShort ? 1 : 2
        return (2 * above + TypeStyle.ui.lineHeight + 1 + lines * TypeStyle.rowTitle.lineHeight).rounded()
    }

    override func draw(_ dirtyRect: NSRect) {
        let first = TypeStyle.ui
        let top = Self.above + first.extraLeading / 2
        let yearWidth = ceil(year.size().width)
        let authorsWidth = min(ceil(authors.size().width), Self.textWidth - yearWidth)
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        authors.draw(with: NSRect(x: Self.side, y: top, width: authorsWidth, height: first.lineHeight), options: options)
        year.draw(with: NSRect(x: Self.side + authorsWidth, y: top, width: yearWidth + 1, height: first.lineHeight), options: options)
        let style = TypeStyle.rowTitle
        title.draw(
            with: NSRect(
                x: Self.side, y: Self.above + first.lineHeight + 1 + style.extraLeading / 2, width: Self.textWidth,
                height: 2 * style.lineHeight - style.extraLeading + 1),
            options: options)
        if !tags.isEmpty { drawTags() }
    }

    private static let tagPad: CGFloat = 6

    /// As many as the line has room for, and how many more there are.
    private func drawTags() {
        let style = TypeStyle.small
        let height = Self.tagHeight - 4, top = bounds.height - Self.above - height + 2
        var x = Self.side
        for (place, tag) in tags.enumerated() {
            let colour = tag.kind.chip, left = tags.count - place
            let words = NSAttributedString(string: tag.value, attributes: style.attributes(colour.words, truncating: true))
            let more = NSAttributedString(string: "+\(left)", attributes: style.attributes(Theme.soft))
            let room = Self.side + Self.textWidth - x - (left > 1 ? ceil(more.size().width) + 6 : 0)
            let ideal = ceil(words.size().width) + 2 * Self.tagPad
            // The first is there in any case, if not whole.
            guard ideal <= room || place == 0 else {
                more.draw(at: NSPoint(x: x + 1, y: top + (height - more.size().height) / 2))
                return
            }
            let box = NSRect(x: x, y: top, width: min(ideal, room), height: height)
            colour.ground.setFill()
            NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            let line = words.size().height
            words.draw(
                with: NSRect(x: x + Self.tagPad, y: top + (height - line) / 2, width: box.width - 2 * Self.tagPad + 1, height: line),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            x = box.maxX + 4
        }
    }
}

/// "Open" or "All papers", with the group menu beside the second.
final class HeadingCell: NSView {
    static let height: CGFloat = 36
    private let label = NSTextField(labelWithString: "")
    private let menuButton = NSButton(title: "", target: nil, action: nil)
    var openMenu: (NSView) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = TypeStyle.heading.font
        label.textColor = Theme.faint
        menuButton.isBordered = false
        menuButton.imagePosition = .imageTrailing
        menuButton.imageHugsTitle = true
        menuButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold))
        menuButton.target = self
        menuButton.action = #selector(press)
        menuButton.setAccessibilityRole(.popUpButton)
        addSubview(label)
        addSubview(menuButton)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    /// - Parameter group: the chosen one; nil for all.
    func show(_ title: String, hasMenu: Bool, group: String?) {
        label.stringValue = title
        menuButton.isHidden = !hasMenu
        let colour = group == nil ? Theme.faint : Theme.ink
        menuButton.attributedTitle = NSAttributedString(
            string: (group ?? "Group") + " ", attributes: (group == nil ? TypeStyle.small : .heading).attributes(colour, truncating: true))
        menuButton.contentTintColor = colour
        menuButton.setAccessibilityLabel(group.map { "Group: \($0)" } ?? "Choose a group")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        label.sizeToFit()
        // The words stand 14 below the row before, and 5 above the next.
        let top = Self.height - 5 - TypeStyle.heading.lineHeight + (TypeStyle.heading.lineHeight - label.frame.height) / 2
        label.setFrameOrigin(NSPoint(x: 16, y: top))
        let size = menuButton.intrinsicContentSize
        let width = min(size.width, bounds.width - label.frame.maxX - 24)
        menuButton.frame = NSRect(x: bounds.width - 13 - width, y: label.frame.midY - 10, width: width, height: 20)
    }

    @objc private func press() { openMenu(menuButton) }
}
