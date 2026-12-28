import AppKit
import Design
import SwiftUI

/// Six colours beside a selection made with the mouse.
struct ColourStrip: View {
    /// The one Return would use.
    let last: Int
    let choose: (Int) -> Void

    static let size = CGSize(width: 6 * 26 + 10, height: 34)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Theme.markNumbers, id: \.self) { number in ColourButton(number: number, isLast: number == last) { choose(number) } }
        }
        .padding(.horizontal, 5)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color.theme(Theme.card), in: Capsule())
        .overlay { Capsule().strokeBorder(Color.theme(Theme.line), lineWidth: 1) }
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Highlight colours")
    }

    /// Room around it for the shadow.
    static let margin: CGFloat = 14

    /// A place for the strip just below or above the selection, in its column, that covers none of
    /// its lines. Nil when it fills the page in sight: the keys still work, and a strip over the
    /// words would not help.
    /// - Parameters:
    ///   - lines: in reading order, in the coordinates of the view, whose y goes up.
    ///   - pointer: where the user let go.
    ///   - bounds: the part of the page that can be seen.
    static func place(beside lines: [CGRect], pointer: CGPoint, in bounds: CGRect) -> CGRect? {
        let seen = lines.filter { $0.intersects(bounds) }
        guard let first = seen.first, let last = seen.last,
            let highest = seen.max(by: { $0.maxY < $1.maxY }), let lowest = seen.min(by: { $0.minY < $1.minY })
        else { return nil }
        let room = bounds.insetBy(dx: 6, dy: 6), gap: CGFloat = 8
        func box(at line: CGRect, y: CGFloat) -> CGRect {
            let column = seen.filter { $0.minX < line.maxX && $0.maxX > line.minX }.reduce(line) { $0.union($1) }
            let inColumn = min(max(pointer.x - size.width / 2, column.minX), max(column.minX, column.maxX - size.width))
            let x = min(max(inColumn, room.minX), max(room.minX, room.maxX - size.width))
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
        func below(_ line: CGRect) -> CGRect { box(at: line, y: line.minY - gap - size.height) }
        func above(_ line: CGRect) -> CGRect { box(at: line, y: line.maxY + gap) }
        // At the end where the pointer already is, so that it has the shorter way.
        func distance(_ line: CGRect) -> CGFloat {
            hypot(max(line.minX - pointer.x, 0, pointer.x - line.maxX), max(line.minY - pointer.y, 0, pointer.y - line.maxY))
        }
        let isAtEnd = distance(last) <= distance(first)
        // With two columns the end of the selection is not its lowest line.
        let places = (isAtEnd ? [below(last), above(first)] : [above(first), below(last)]) + [below(lowest), above(highest)]
        return places.first { place in
            room.contains(place) && !seen.contains { $0.insetBy(dx: -2, dy: -2).intersects(place) }
        }
    }
}

private struct ColourButton: View {
    let number: Int
    let isLast: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Circle().fill(Color.theme(Theme.mark(number))).frame(width: isHovered ? 18 : 15, height: isHovered ? 18 : 15)
                .overlay { if isLast { Circle().strokeBorder(Color.theme(Theme.ink).opacity(0.55), lineWidth: 1.5) } }
                .frame(width: 26, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { isHovered = $0 }
        .help("\(Theme.markName(number))  \(number)")
        .accessibilityLabel("Highlight in \(Theme.markName(number).lowercased())")
    }
}
