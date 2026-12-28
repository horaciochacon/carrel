import CoreGraphics

/// The way a line runs on the page. A table on a turned page runs up or down in page coordinates.
enum Direction: Sendable {
    case right, up, left, down

    /// The box as it would be if the text ran to the right with the next line below.
    func upright(_ box: CGRect) -> CGRect {
        switch self {
        case .right: box
        case .up: CGRect(x: box.minY, y: -box.maxX, width: box.height, height: box.width)
        case .left: CGRect(x: -box.maxX, y: -box.maxY, width: box.width, height: box.height)
        case .down: CGRect(x: -box.maxY, y: box.minX, width: box.height, height: box.width)
        }
    }
}

/// A piece of text on one line of one column.
struct Line: Sendable {
    /// Without the blanks around them.
    var characters: Range<Int>
    var direction: Direction
    /// Upright; null when the characters have no place.
    var box: CGRect
}

extension Line {
    /// Whether `other` starts lower down the page than this line, rather than on the same row.
    func isAbove(_ other: Line) -> Bool {
        direction == other.direction && box.midY - other.box.midY > min(box.height, other.box.height) / 2
    }

    func sharesColumn(with other: Line) -> Bool {
        direction == other.direction && !box.isNull && !other.box.isNull
            && min(box.maxX, other.box.maxX) > max(box.minX, other.box.minX)
    }

    /// The order of the string, except that a line comes after every line above it in its column.
    /// Going down always goes on in this order, which is why it cannot walk in a circle.
    static func readingOrder(of lines: [Line]) -> [Int] {
        let below = lines.map { line in lines.indices.filter { line.sharesColumn(with: lines[$0]) && line.isAbove(lines[$0]) } }
        var waitsFor = Array(repeating: 0, count: lines.count)
        for line in below.joined() { waitsFor[line] += 1 }
        var order: [Int] = []
        var isDone = Array(repeating: false, count: lines.count)
        // Everything before this has had its turn.
        var first = 0
        while order.count < lines.count {
            // Lines above each other cannot form a circle, so there is always one that waits for none.
            guard let next = (first..<lines.count).first(where: { !isDone[$0] && waitsFor[$0] == 0 }) else { break }
            order.append(next)
            isDone[next] = true
            for line in below[next] { waitsFor[line] -= 1 }
            while first < lines.count, isDone[first] { first += 1 }
        }
        return order
    }

    /// Lines come from where the characters stand. A line break in the string counts only where that
    /// leaves doubt: it can come in the middle of a line, and be missing between two columns.
    static func find(in string: String, kinds: [PageText.Kind], boxes: [CGRect]) -> [Line] {
        var lines: [Line] = []
        var last = CGRect.null
        for piece in pieces(of: string, boxes: boxes) {
            var isAfterBreak = true
            for character in piece.characters where kinds[character] != .blank {
                let box = boxes[character].isNull ? .null : piece.direction.upright(boxes[character])
                if let line = lines.last, line.direction == piece.direction,
                    continues(from: last, to: box, afterBreak: isAfterBreak)
                {
                    lines[lines.count - 1].characters = line.characters.lowerBound..<character + 1
                    lines[lines.count - 1].box = line.box.union(box)
                } else {
                    lines.append(Line(characters: character..<character + 1, direction: piece.direction, box: box))
                    last = .null
                }
                if !box.isNull { last = box }
                isAfterBreak = false
            }
        }
        return lines
    }

    private static func continues(from last: CGRect, to next: CGRect, afterBreak: Bool) -> Bool {
        guard !last.isNull, !next.isNull else { return !afterBreak }
        let height = min(last.height, next.height)
        let overlap = min(last.maxY, next.maxY) - max(last.minY, next.minY)
        guard overlap >= height / 2 else { return false }
        // Spaces are up to half as wide as the line is high, a little more in justified text, and
        // the space between columns is wider. Where PDFKit already saw a break, less is enough.
        guard next.minX - last.maxX <= height * (afterBreak ? 0.75 : 1.25) else { return false }
        // A step back is an accent, or a script that runs to the left; a longer one is a new line.
        return afterBreak ? next.minX >= last.midX : next.minX >= last.minX - 1.5 * height
    }

    // MARK: Direction

    private struct Piece {
        var characters: Range<Int>
        var direction: Direction
    }

    /// The text between line breaks, each with the way it runs. One or two letters do not show
    /// it, so they follow the rest of the page.
    private static func pieces(of string: String, boxes: [CGRect]) -> [Piece] {
        var found: [(characters: Range<Int>, direction: Direction?)] = []
        var start = 0
        var runsLeft = false
        func close(at end: Int) {
            if end > start { found.append((start..<end, direction(of: boxes[start..<end], runsLeft: runsLeft))) }
            start = end + 1
            runsLeft = false
        }
        for (place, character) in string.enumerated() {
            if character.isNewline {
                close(at: place)
            } else if !runsLeft, let scalar = character.unicodeScalars.first {
                runsLeft = scalar.runsLeft
            }
        }
        close(at: boxes.count)

        var votes: [Direction: Int] = [:]
        for piece in found {
            if let direction = piece.direction { votes[direction, default: 0] += piece.characters.count }
        }
        let usual = votes.max { $0.value < $1.value }?.key ?? .right
        return found.map { Piece(characters: $0.characters, direction: $0.direction ?? usual) }
    }

    private static func direction(of boxes: ArraySlice<CGRect>, runsLeft: Bool) -> Direction? {
        var x: CGFloat = 0, y: CGFloat = 0
        var last = CGRect.null
        var steps = 0
        for box in boxes where !box.isNull {
            defer { last = box }
            guard !last.isNull else { continue }
            let step = CGVector(dx: box.midX - last.midX, dy: box.midY - last.midY)
            // Longer steps go to another line or column.
            let reach = 1.5 * max(box.width, box.height, last.width, last.height)
            guard abs(step.dx) <= reach, abs(step.dy) <= reach else { continue }
            x += step.dx
            y += step.dy
            steps += 1
        }
        guard steps >= 2 else { return nil }
        if abs(y) > 2 * abs(x) { return y > 0 ? .up : .down }
        return x < 0 && !runsLeft ? .left : .right
    }
}

extension Unicode.Scalar {
    /// Hebrew, Arabic and the scripts beside them.
    fileprivate var runsLeft: Bool {
        (0x590...0x8FF).contains(value) || (0xFB1D...0xFDFF).contains(value) || (0xFE70...0xFEFC).contains(value)
    }
}
