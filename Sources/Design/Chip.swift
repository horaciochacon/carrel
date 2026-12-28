import AppKit
import SwiftUI

/// The two colours of a small label, for its ground and its words.
public struct ChipColour: Sendable {
    public let ground: NSColor
    public let words: NSColor

    public static let violet = ChipColour(light: (0xECE9FB, 0x51429F), dark: (0x2C2650, 0xC4BAFF))
    public static let teal = ChipColour(light: (0xDDF3EC, 0x0B5F4B), dark: (0x12382F, 0x7FDCC0))
    public static let orange = ChipColour(light: (0xFBE9D9, 0x8A3F0B), dark: (0x432812, 0xF7B583))
    public static let blue = ChipColour(light: (0xE1EDFB, 0x1B5290), dark: (0x17304D, 0x9CC9FA))
    public static let pink = ChipColour(light: (0xFAE4EE, 0x8E2C59), dark: (0x45203A, 0xF5A9CC))
    public static let green = ChipColour(light: (0xE5F2DA, 0x37620F), dark: (0x26391A, 0xB0DB86))
    public static let grey = ChipColour(light: (0xE4E6E9, 0x4A5057), dark: (0x2C333C, 0xBAC3CC))
    public static let all = [violet, teal, orange, blue, pink, green, grey]

    private init(light: (Int, Int), dark: (Int, Int)) {
        ground = Theme.colour(light.0, dark.0)
        words = Theme.colour(light.1, dark.1)
    }
}

public struct Chip: View {
    let text: String
    let colour: ChipColour
    public init(_ text: String, colour: ChipColour) { (self.text, self.colour) = (text, colour) }

    public var body: some View {
        Text(text).type(.small).lineLimit(1).foregroundStyle(Color.theme(colour.words))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.theme(colour.ground), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// One after the other, on as many lines as it takes.
public struct Flow: Layout {
    let spacing: CGFloat
    public init(spacing: CGFloat = 6) { self.spacing = spacing }

    private func places(_ views: Subviews, width: CGFloat) -> (places: [CGRect], size: CGSize) {
        var places: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in views {
            let ideal = view.sizeThatFits(.unspecified)
            let size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            (x, line) = (x + size.width + spacing, max(line, size.height))
            widest = max(widest, x - spacing)
        }
        return (places, CGSize(width: widest, height: y + line))
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        places(subviews, width: proposal.width ?? .infinity).size
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(subviews, width: bounds.width).places) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}
