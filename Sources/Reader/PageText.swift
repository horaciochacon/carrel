import CoreGraphics
import Library

/// The text of one page and where each character stands, as plain values.
///
/// Every place and range is a UTF-16 offset into `PDFPage.string`. Motions, rectangles and quotes
/// work on whole characters, so none of them cuts a letter from its accent.
struct PageText: Sendable {
    enum Kind: Sendable { case blank, word, mark }

    let string: String
    let length: Int
    /// Where each character begins, what it is, and its place on the page, which is null when unknown.
    let starts: [Int]
    let kinds: [Kind]
    let boxes: [CGRect]
    let layout: [Line]
    /// The lines in the order of reading, and the turn of each in it.
    let order: [Int]
    let turns: [Int]

    /// Pieces of text that stand on one line of one column, without the blanks around them, in the
    /// order of the string.
    let lines: [Range<Int>]

    /// - Parameter bounds: one for each UTF-16 unit, in the page's own coordinates. Units without
    ///   usable bounds are part of the text and have no place.
    init(string: String, bounds: [CGRect]) {
        var starts: [Int] = [], kinds: [Kind] = [], boxes: [CGRect] = []
        let length = string.utf16.count
        starts.reserveCapacity(length)
        kinds.reserveCapacity(length)
        boxes.reserveCapacity(length)
        var place = 0
        for character in string {
            let end = place + character.utf16.count
            var box = CGRect.null
            for unit in place..<min(end, max(place, bounds.count)) where bounds[unit].isUsable {
                box = box.union(bounds[unit])
            }
            starts.append(place)
            kinds.append(Kind(character))
            boxes.append(character.isNewline ? .null : box)
            place = end
        }
        self.string = string
        self.length = length
        self.starts = starts
        self.kinds = kinds
        self.boxes = boxes
        layout = Line.find(in: string, kinds: kinds, boxes: boxes)
        order = Line.readingOrder(of: layout)
        var turns = Array(repeating: 0, count: order.count)
        for (turn, line) in order.enumerated() { turns[line] = turn }
        self.turns = turns
        lines = layout.map { line in
            let last = line.characters.upperBound
            return starts[line.characters.lowerBound]..<(last < starts.count ? starts[last] : length)
        }
    }

    /// One rectangle for each line the range touches, in the page's own coordinates, which are the
    /// ones annotations use however the page is turned.
    func rects(for r: Range<Int>) -> [Rect] {
        let chosen = characters(in: r)
        return layout.compactMap { line in
            var box = CGRect.null
            for character in line.characters.clamped(to: chosen) where kinds[character] != .blank {
                box = box.union(boxes[character])
            }
            return box.isNull ? nil : Rect(x: box.minX, y: box.minY, w: box.width, h: box.height)
        }
    }

    // MARK: Characters

    /// The character that an offset falls in; the nearest one when it is outside the text.
    func character(at offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }

    /// Every character the range touches.
    func characters(in r: Range<Int>) -> Range<Int> {
        let r = r.clamped(to: 0..<length)
        return r.isEmpty ? 0..<0 : character(at: r.lowerBound)..<character(at: r.upperBound - 1) + 1
    }
}

extension PageText.Kind {
    init(_ character: Character) {
        if character.isWhitespace {
            self = .blank
        } else if character.isLetter || character.isNumber || character == "_" {
            self = .word
        } else {
            self = .mark
        }
    }
}

extension CGRect {
    var isUsable: Bool { !isNull && !isInfinite && width > 0 && height > 0 }
}

extension [CGRect] {
    /// Around them all; null without any.
    var union: CGRect { reduce(.null) { $0.union($1) } }
}
