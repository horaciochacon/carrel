import AppKit
import SwiftUI

/// A font with the space its lines take.
public struct TypeStyle: Sendable {
    public let size: CGFloat
    /// From one line to the next, as a multiple of the size.
    public let leading: CGFloat
    /// Never changes once made. The SDK does not say so.
    public nonisolated(unsafe) let font: NSFont
    /// What has to come between two lines beyond what the font has itself.
    public let extraLeading: CGFloat

    private enum Face { case ui, read, mono }

    /// Buttons, tabs and rows.
    public static let ui = TypeStyle(.ui, 13, 1.4)
    public static let uiStrong = TypeStyle(.ui, 13, 1.4, .semibold)
    public static let heading = TypeStyle(.ui, 12, 1.4, .semibold)
    public static let small = TypeStyle(.ui, 12, 1.4)
    /// A paper's title in the catalogue.
    public static let rowTitle = TypeStyle(.ui, 12.5, 1.35)
    /// A paper's title at the head of the right panel.
    public static let title = TypeStyle(.read, 19, 1.25, .bold)
    public static let quote = TypeStyle(.read, 14, 1.42)
    public static let thought = TypeStyle(.read, 14.5, 1.42)
    public static let mono = TypeStyle(.mono, 12, 1.4)

    private init(_ face: Face, _ size: CGFloat, _ leading: CGFloat, _ weight: NSFont.Weight = .regular) {
        self.size = size
        self.leading = leading
        let font = Self.font(face, size, weight)
        self.font = font
        extraLeading = max(0, size * leading - (font.ascender - font.descender + font.leading))
    }

    private static func font(_ face: Face, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        switch face {
        case .ui: return .systemFont(ofSize: size, weight: weight)
        case .mono: return .monospacedSystemFont(ofSize: size, weight: weight)
        case .read:
            // Charter comes with every Mac; New York stands in should that ever change.
            if let charter = NSFont(name: weight == .bold ? "Charter-Bold" : "Charter-Roman", size: size) { return charter }
            let system = NSFont.systemFont(ofSize: size, weight: weight)
            return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        }
    }

    /// The height of one line.
    public var lineHeight: CGFloat { size * leading }

    public func attributes(_ colour: NSColor, truncating: Bool = false) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = extraLeading
        if truncating { paragraph.lineBreakMode = .byTruncatingTail }
        return [.font: font, .foregroundColor: colour, .paragraphStyle: paragraph]
    }
}

extension TypeStyle {
    /// The text itself if it fits. Otherwise as much as does, ending at a whole word, where the
    /// Mac's own shortening would stop in the middle of one.
    public func fitted(_ text: String, width: CGFloat, lines: Int) -> String {
        let string = NSAttributedString(string: text, attributes: [.font: font])
        let setter = CTTypesetterCreateWithAttributedString(string)
        let whole = text as NSString
        var start = 0
        var kept: [String] = []
        for number in 1...max(lines, 1) {
            let count = CTTypesetterSuggestLineBreak(setter, start, width)
            guard start + count < whole.length else { return text }
            guard number == lines else {
                kept.append(whole.substring(with: NSRange(location: start, length: count)).trimmingCharacters(in: .whitespacesAndNewlines))
                start += count
                continue
            }
            var last = whole.substring(with: NSRange(location: start, length: count)).trimmingCharacters(in: .whitespacesAndNewlines)
            while self.width(of: last + "…") > width, !last.isEmpty {
                // One word that is wider than the line is all there is to cut.
                if let space = last.lastIndex(where: \.isWhitespace) { last = String(last[..<space]) } else { last.removeLast() }
            }
            kept.append(last.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ",;:"))) + "…")
        }
        return kept.joined(separator: "\n")
    }

    public func width(of text: String) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
}

extension View {
    /// Font and line spacing together, with the same space above the first line and below the
    /// last as half of that between two.
    public func type(_ style: TypeStyle) -> some View {
        font(Font(style.font)).lineSpacing(style.extraLeading).padding(.vertical, style.extraLeading / 2)
    }
}
