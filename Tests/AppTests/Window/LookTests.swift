import AppKit
import Design
import Kit
import Library
import SwiftUI
import Testing

@testable import App

/// As WCAG counts it: 4.5 for words.
@MainActor private func contrast(_ one: NSColor, _ other: NSColor, _ look: NSAppearance.Name) throws -> Double {
    func light(_ colour: NSColor) throws -> Double {
        var parts: [Double] = []
        try #require(NSAppearance(named: look)).performAsCurrentDrawingAppearance {
            guard let colour = colour.usingColorSpace(.sRGB) else { return }
            parts = [colour.redComponent, colour.greenComponent, colour.blueComponent].map {
                $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
            }
        }
        try #require(parts.count == 3)
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
    }
    let (a, b) = (try light(one), try light(other))
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

extension AppTests {
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func wordsStandOutEnough(look: NSAppearance.Name) throws {
        let grounds = [Theme.side, Theme.desk, Theme.card, Theme.hover, Theme.well, Theme.on]
        for ground in grounds {
            for words in [Theme.ink, Theme.soft] { #expect(try contrast(words, ground, look) >= 4.5) }
        }
        for ground in [Theme.side, Theme.card] {
            for words in [Theme.faint, Theme.link, Theme.warning] { #expect(try contrast(words, ground, look) >= 4.5) }
        }
        for chip in ChipColour.all { #expect(try contrast(chip.words, chip.ground, look) >= 4.5) }
    }

    /// The library names them too, in files that are read without the app.
    @Test func coloursHaveOneName() {
        for number in 1...6 {
            let mark = Highlight(id: "", part: "", page: 0, rects: [], start: nil, length: nil, colour: number, text: "", created: Date())
            #expect(mark.colourName == Theme.markName(number).lowercased())
        }
    }

    @Test func shortenedTitlesEndAtAWord() {
        let title = "Assessing how well a simple grid model captures uneven street growth in fast growing river towns"
        let short = PaperCell.shortened(title)
        #expect(short.hasSuffix("…"))
        let words = title.split(separator: " ")
        let kept = short.dropLast().split(whereSeparator: \.isWhitespace)
        #expect(kept.count > 5)
        #expect(Array(words.prefix(kept.count)) == Array(kept))
        #expect(PaperCell.shortened("Street trees") == "Street trees")
        #expect(PaperCell.shortened("") == "")
        // One endless word still has to give way.
        #expect(PaperCell.shortened(String(repeating: "m", count: 200)).hasSuffix("…"))
    }

    /// The Mac lays a blur over the top of whatever scrolls under a title bar. In the picture of a
    /// window it comes out as a solid block, and on the screen it would veil the paper's title.
    @Test func nothingVeilsThePanel() async throws {
        let room = try await Room(highlights: 40)
        room.open(0)
        try await room.settle()
        let scrolls = room.views(NSScrollView.self)
        #expect(scrolls.count >= 2)
        func veils(_ view: NSView) -> [String] {
            (view.className.contains("ScrollPocket") && !view.isHidden ? [view.className] : []) + view.subviews.flatMap(veils)
        }
        let whole = try #require(room.window.window.contentView?.superview)
        #expect(veils(whole).isEmpty)
        // Scrolled, it still draws up to the window's edge and does not stop below the title bar.
        room.work.focus = .panel
        room.window.catchUp()
        room.press("G")
        try await room.settle()
        #expect(veils(whole).isEmpty)
    }

    /// The Mac moves them back when it lays out the title bar again, as on a change to dark.
    @Test func windowButtonsStayInTheirRow() async throws {
        let room = try await Room(papers: 1)
        let window = room.window.window
        let close = try #require(window.standardWindowButton(.closeButton))
        func middle() -> CGFloat { window.frame.height - close.convert(close.bounds, to: nil).midY }
        #expect(abs(middle() - Metrics.topBar / 2) <= 1)
        let places = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
            .map { $0.convert($0.bounds, to: nil).minX }
        #expect(places.first == 18)
        #expect(zip(places, places.dropFirst()).allSatisfy { $1 - $0 >= 20 })
        close.superview?.superview?.setFrameSize(NSSize(width: window.frame.width, height: 32))
        close.setFrameOrigin(NSPoint(x: 7, y: 6))
        #expect(abs(middle() - Metrics.topBar / 2) <= 1)
        let others = [NSWindow.ButtonType.miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
        #expect(([close] + others).map { $0.convert($0.bounds, to: nil).minX } == places)
    }

    @Test func aTabGivesUpTheLeastFirst() {
        #expect(TabStrip.name("Okafor Bello et al.", width: 200) == "Okafor Bello et al.")
        #expect(TabStrip.name("Okafor Bello et al.", width: 90) == "Okafor Bello")
        // The tab itself cuts what is still too long.
        #expect(TabStrip.name("Okafor Bello et al.", width: 30) == "Okafor Bello")
        #expect(TabStrip.name("Harlow & Islam", width: 30) == "Harlow & Islam")
    }

    @Test func paletteShowsWholeRows() {
        let heights: [CGFloat] = [30] + Array(repeating: 34, count: 20)
        let height = PaletteView.height(of: heights)
        // Whole rows, then a little of the next.
        let rows = (height - 30 - PaletteView.peek) / 34
        #expect(rows == rows.rounded())
        #expect(PaletteView.height(of: [30, 34, 34]) == 98 + PaletteView.margin)
    }

    /// Only the rows in sight are made, so they must be the right ones wherever the list stands.
    @Test func theChosenRowStaysInSight() async throws {
        let room = try await Room()
        let palette = room.shell.palette
        room.work.run("palette")
        _ = await room.eventually { room.window.window.firstResponder is NSTextView }
        /// The part of the list with the chosen row's ground, from the top; nil if it is not drawn.
        func chosenRow() -> CGFloat? {
            guard let content = room.window.window.contentView,
                let list = room.views(NSScrollView.self).first(where: { $0.frame.width == 580 }),
                let picture = content.bitmapImageRepForCachingDisplay(in: content.bounds)
            else { return nil }
            content.cacheDisplay(in: content.bounds, to: picture)
            let frame = list.convert(list.bounds, to: content)
            let scale = CGFloat(picture.pixelsWide) / content.bounds.width
            let top = content.isFlipped ? frame.minY : content.bounds.height - frame.maxY
            func colour(_ y: CGFloat) -> NSColor? { picture.colorAt(x: Int((frame.minX + 10) * scale), y: Int((top + y) * scale)) }
            guard let card = colour(20) else { return nil }
            return stride(from: PaletteView.peek + 2, to: frame.height - PaletteView.peek, by: 2).first { y in
                colour(y).map { abs($0.brightnessComponent - card.brightnessComponent) > 0.01 } ?? false
            }
        }
        #expect(await room.eventually { chosenRow() != nil })
        for step in [8, 8, 8, -8, 40, -5, -40] {
            palette.move(step)
            try await room.settle()
            #expect(await room.eventually { chosenRow() != nil }, "after \(step)")
        }
        // Nothing found while the list was scrolled, and then all of it again.
        palette.move(40)
        try await room.settle()
        palette.query = "qqqqqq"
        #expect(await room.eventually { palette.items.isEmpty })
        try await room.settle()
        palette.query = ""
        #expect(await room.eventually { !palette.items.isEmpty })
        try await room.settle()
        #expect(await room.eventually { chosenRow().map { $0 < 60 } ?? false })
    }
}
