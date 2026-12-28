import SwiftUI

/// Ground that appears under the pointer, and stays under what is chosen.
struct Ground: ViewModifier {
    let isOn: Bool
    let on: NSColor
    let corner: CGFloat
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                isOn ? Color.theme(on) : isHovered ? Color.theme(Theme.hover) : .clear,
                in: RoundedRectangle(cornerRadius: corner)
            )
            .contentShape(RoundedRectangle(cornerRadius: corner))
            .onHover { isHovered = $0 }
    }
}

extension View {
    /// - Parameter on: the ground while chosen.
    public func ground(isOn: Bool = false, on: NSColor = Theme.on, corner: CGFloat = Metrics.corner) -> some View {
        modifier(Ground(isOn: isOn, on: on, corner: corner))
    }

    /// Shows what the keyboard acts on.
    public func keyboardRing(_ isShown: Bool, corner: CGFloat = Metrics.corner) -> some View {
        overlay {
            RoundedRectangle(cornerRadius: corner).strokeBorder(Color.theme(Theme.link), lineWidth: 2).opacity(isShown ? 1 : 0)
        }
    }
}

/// A button that is only a picture, with its name for VoiceOver and as a tip.
public struct IconButton: View {
    let symbol: String
    let label: String
    let tip: String
    let action: () -> Void

    /// - Parameter keys: shown in the tip.
    public init(_ symbol: String, label: String, keys: String? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        tip = keys.map { "\(label)  \($0)" } ?? label
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14.5)).foregroundStyle(Color.theme(Theme.soft))
                .frame(width: 30, height: 28).ground(corner: 7)
        }
        .buttonStyle(.plain)
        .help(tip)
        .accessibilityLabel(label)
    }
}

/// One of a few, side by side in a shared ground.
public struct Segments: View {
    public struct Item: Identifiable, Equatable {
        public let id: String
        public let label: String
        public init(id: String, label: String) {
            self.id = id
            self.label = label
        }
    }

    let items: [Item]
    let chosen: String?
    let choose: (String) -> Void

    public init(_ items: [Item], chosen: String?, choose: @escaping (String) -> Void) {
        self.items = items
        self.chosen = chosen
        self.choose = choose
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isOn = item.id == chosen
                Button {
                    choose(item.id)
                } label: {
                    Text(item.label).type(isOn ? .uiStrong : .ui).lineLimit(1)
                        .foregroundStyle(Color.theme(isOn ? Theme.ink : Theme.soft))
                        .padding(.horizontal, 13).padding(.vertical, 3)
                        .background(isOn ? Color.theme(Theme.tab) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.theme(Theme.well), in: RoundedRectangle(cornerRadius: Metrics.corner))
    }
}

/// Words that can be clicked, without a frame of their own.
public struct QuietButton: View {
    let title: String
    let colour: NSColor
    let action: () -> Void

    public init(_ title: String, colour: NSColor = Theme.faint, action: @escaping () -> Void) {
        self.title = title
        self.colour = colour
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title).type(.ui).lineLimit(1).foregroundStyle(Color.theme(colour))
                .padding(.horizontal, 8).padding(.vertical, 3).ground(corner: 6)
        }
        .buttonStyle(.plain)
    }
}

/// Keys, beside the command they run.
public struct KeyLabel: View {
    let keys: String
    public init(_ keys: String) { self.keys = keys }

    public var body: some View {
        Text(keys).type(.small).foregroundStyle(Color.theme(Theme.soft))
            .padding(.horizontal, 7).padding(.vertical, 1)
            .background(Color.theme(Theme.hover), in: RoundedRectangle(cornerRadius: 5))
    }
}

/// What stands where there is nothing yet: what is the case, and what to do next.
public struct EmptyNote: View {
    let title: String
    let message: String
    let button: String?
    let action: () -> Void

    public init(_ title: String, _ message: String = "", button: String? = nil, action: @escaping () -> Void = {}) {
        self.title = title
        self.message = message
        self.button = button
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 6) {
            Text(title).type(.uiStrong).foregroundStyle(Color.theme(Theme.ink))
            if !message.isEmpty { Text(message).type(.ui).foregroundStyle(Color.theme(Theme.soft)) }
            if let button { Button(button, action: action).padding(.top, 8) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 340)
        .padding(20)
        .accessibilityElement(children: .contain)
    }
}

/// Something is wrong, said beside what it is about.
public struct Warning: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View { Message(text, isGood: false) }
}

/// A line that begins with a sign for what it is.
public struct Message: View {
    let text: String
    let isGood: Bool
    /// - Parameter isGood: something was done; otherwise something is wrong.
    public init(_ text: String, isGood: Bool) { (self.text, self.isGood) = (text, isGood) }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 11))
                .foregroundStyle(Color.theme(isGood ? Theme.link : Theme.warning)).accessibilityLabel(isGood ? "Done" : "Warning")
            Text(text).type(.small).foregroundStyle(Color.theme(Theme.ink)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
