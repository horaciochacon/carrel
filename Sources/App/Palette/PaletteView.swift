import AppKit
import Design
import Kit
import SwiftUI

/// One box for every command and every paper.
struct PaletteView: View {
    let workspace: Workspace
    let palette: PaletteModel
    @State private var hovered: String?

    @State private var position = ScrollPosition(edge: .top)
    /// Where the rows in sight begin.
    @State private var from: CGFloat = 0
    @State private var isMoreAbove = false
    @State private var isAtEnd = false
    /// How far the list is scrolled to the point, which nothing has to be drawn for.
    @State private var place = Place()
    private final class Place { var offset: CGFloat = 0 }

    private static let rowHeight: CGFloat = 34
    private static let headingHeight: CGFloat = 30
    static let margin: CGFloat = 6
    /// How much of the next row shows, to say that there is more.
    static let peek: CGFloat = 14
    private static let width: CGFloat = 580
    /// About ten rows, which is as much as anyone takes in at a glance.
    private static let tallest: CGFloat = 410

    /// Whole rows, so that only what goes on out of sight fades.
    static func height(of lines: [CGFloat]) -> CGFloat {
        let whole = lines.reduce(margin, +)
        guard whole > tallest else { return whole }
        var height: CGFloat = 0
        for line in lines where height + line + peek <= tallest { height += line }
        return height + peek
    }

    var body: some View {
        ZStack(alignment: .top) {
            // A click anywhere else closes it.
            Color.black.opacity(0.08).contentShape(Rectangle()).onTapGesture { palette.close() }.accessibilityHidden(true)
            VStack(spacing: 0) {
                PaletteField(workspace: workspace, palette: palette).frame(height: 24).padding(.horizontal, 18).padding(.vertical, 14)
                Color.theme(Theme.line).frame(height: 1)
                if palette.items.isEmpty { nothing } else { list }
            }
            .frame(width: Self.width)
            .floatingCard()
            .padding(.top, 96)
            .accessibilityElement(children: .contain).accessibilityLabel(palette.choices?.heading ?? "Command palette")
            .accessibilityAddTraits(.isModal)
        }
    }

    private var nothing: some View {
        Text(palette.nothing)
            .type(.ui).foregroundStyle(Color.theme(Theme.soft)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 14)
    }

    /// The items with a heading above each kind.
    @MainActor private enum Line {
        case heading(String), item(Int, PaletteModel.Item)
        var height: CGFloat { if case .heading = self { headingHeight } else { rowHeight } }
    }

    private var lines: [Line] {
        var lines: [Line] = []
        for (place, item) in palette.items.enumerated() {
            if place == 0 || palette.items[place - 1].isPaper != item.isPaper {
                lines.append(
                    .heading(palette.choices?.heading ?? (!item.isPaper ? "Commands" : palette.isStart ? "Recent papers" : "Papers")))
            }
            lines.append(.item(place, item))
        }
        return lines
    }

    /// Views are made for the places in sight only, and stay there while the words in them change.
    /// Making and removing rows on every letter is what would take the time.
    private var list: some View {
        let lines = lines
        let tops = lines.reduce(into: [CGFloat(0)]) { $0.append($0[$0.count - 1] + $1.height) }
        let height = Self.height(of: lines.map(\.height))
        let whole = tops[lines.count] + Self.margin
        let inSight = lines.indices.filter { tops[$0 + 1] > from && tops[$0] < from + height + Self.rowHeight }
        return ScrollView {
            ZStack(alignment: .topLeading) {
                ForEach(Array(inSight.enumerated()), id: \.offset) { _, number in
                    line(lines[number]).offset(y: tops[number])
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading).frame(height: whole, alignment: .topLeading)
            .padding(.horizontal, Self.margin)
        }
        .scrollPosition($position)
        .frame(height: height)
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentOffset.y
        } action: { _, now in
            place.offset = now
            // By whole rows, so that most steps of a scroll make nothing new.
            let first = max(0, (now / Self.rowHeight).rounded(.down) * Self.rowHeight)
            if first != from { from = first }
            if isMoreAbove != (now > 1) { isMoreAbove = now > 1 }
        }
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 1
        } action: {
            isAtEnd = $1
        }
        // What goes on out of sight fades, instead of looking cut off.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(isMoreAbove ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.peek)
                Color.black
                LinearGradient(
                    colors: [.black, .black.opacity(whole <= height || isAtEnd ? 1 : 0)], startPoint: .top, endPoint: .bottom
                )
                .frame(height: Self.peek)
            }
        }
        .onChange(of: palette.chosen) { _, chosen in
            guard let number = lines.firstIndex(where: { if case .item(chosen, _) = $0 { true } else { false } }) else { return }
            // With the one next to it, so that the chosen row is never in the part that fades.
            let top = chosen == 0 ? 0 : max(0, tops[number] - Self.rowHeight)
            let bottom = min(whole, tops[number + 1] + Self.rowHeight)
            if top < place.offset {
                position.scrollTo(y: top)
            } else if bottom > place.offset + height {
                position.scrollTo(y: bottom - height)
            }
        }
        .onChange(of: palette.items) { position.scrollTo(edge: .top) }
        // It was gone while nothing was found, and begins at the top again.
        .onAppear {
            from = 0
            place.offset = 0
            isMoreAbove = false
            isAtEnd = false
            position.scrollTo(edge: .top)
        }
    }

    @ViewBuilder private func line(_ line: Line) -> some View {
        switch line {
        case .heading(let title):
            Text(title).type(.heading).foregroundStyle(Color.theme(Theme.faint))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.horizontal, 12).padding(.bottom, 4).frame(height: Self.headingHeight)
                .accessibilityAddTraits(.isHeader)
        case .item(let place, let item):
            row(item, isChosen: place == palette.chosen) { palette.choose(in: workspace, at: place) }
        }
    }

    private func row(_ item: PaletteModel.Item, isChosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if palette.choices == nil {
                    Image(systemName: item.isPaper ? "doc.text" : "chevron.right").font(
                        .system(size: item.isPaper ? 12 : 9, weight: .medium)
                    )
                    .foregroundStyle(Color.theme(Theme.faint)).frame(width: 16).accessibilityHidden(true)
                }
                Text(item.title).type(item.isPaper ? .uiStrong : .ui).lineLimit(1).foregroundStyle(Color.theme(Theme.ink)).layoutPriority(1)
                if let detail = item.detail {
                    // What is left of the row beside its margins, the picture, the name and the gaps after both texts.
                    let room = Self.width - 2 * Self.margin - 24 - 26 - 20 - TypeStyle.uiStrong.width(of: item.title) - 1
                    Text(TypeStyle.ui.fitted(detail, width: room, lines: 1)).type(.ui).lineLimit(1).foregroundStyle(Color.theme(Theme.soft))
                }
                Spacer(minLength: 0)
                if let keys = item.keys { KeyLabel(keys) }
                if let note = item.note { Text(note).type(.ui).monospacedDigit().fixedSize().foregroundStyle(Color.theme(Theme.soft)) }
            }
            // Deep ones stop, so that there is room for their words.
            .padding(.leading, CGFloat(min(item.level, 6)) * 18)
            .padding(.horizontal, 12).frame(height: Self.rowHeight)
            .background(
                isChosen ? Color.theme(Theme.on) : hovered == item.id ? Color.theme(Theme.hover) : .clear,
                in: RoundedRectangle(cornerRadius: Metrics.corner)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? item.id : hovered == item.id ? nil : hovered }
        .accessibilityLabel(
            item.isPaper ? "Paper: \(item.searched)" : [item.title, item.keys, item.note].compactMap(\.self).joined(separator: ", ")
        )
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A field that has the keyboard from the moment it is there.
struct PaletteField: NSViewRepresentable {
    let workspace: Workspace
    let palette: PaletteModel

    func makeCoordinator() -> Coordinator { Coordinator(workspace: workspace, palette: palette) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.makePlain(font: .systemFont(ofSize: 17))
        field.placeholderAttributedString = NSAttributedString(
            string: palette.prompt, attributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: Theme.soft])
        field.setAccessibilityLabel(palette.prompt)
        return field
    }

    func updateNSView(_ field: Field, context: Context) { context.coordinator.update(field) }

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        let workspace: Workspace
        let palette: PaletteModel
        /// From when the words are handed over until they are stored. SwiftUI may come round in between,
        /// and what it would bring is from before the letter.
        private var isStoring = false

        init(workspace: Workspace, palette: PaletteModel) {
            self.workspace = workspace
            self.palette = palette
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            isStoring = true
            palette.query = field.stringValue
            isStoring = false
        }

        func update(_ field: NSTextField) {
            // Read in any case, or SwiftUI would not come round for the next change.
            let query = palette.query
            guard !isStoring, field.stringValue != query else { return }
            field.stringValue = query
            field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): palette.choose(in: workspace)
            case #selector(NSResponder.cancelOperation(_:)): palette.close()
            // Control-n and Control-p arrive as these too.
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): palette.move(1)
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): palette.move(-1)
            case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): palette.move(8)
            case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): palette.move(-8)
            default: return false
            }
            return true
        }
    }
}
