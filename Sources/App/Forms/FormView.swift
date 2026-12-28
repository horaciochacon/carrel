import AppKit
import Design
import SwiftUI

/// Over the whole window, so that nothing under it can be clicked.
final class FormGround: NSView {
    private let hosting: NSHostingView<FormCard>

    init(_ form: Form) {
        hosting = NSHostingView(fixed: FormCard(form: form))
        super.init(frame: .zero)
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
        form.ground = self
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(form.title)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
}

struct FormCard: View {
    let form: Form
    static let margin: CGFloat = 22

    /// The tallest form just fits in the smallest window.
    private static func top(in height: CGFloat) -> CGFloat { height < 640 ? 14 : 60 }

    var body: some View {
        GeometryReader { window in card(top: Self.top(in: window.size.height)) }
    }

    private func card(top: CGFloat) -> some View {
        ZStack(alignment: .top) {
            // What the user has filled in is not thrown away by a click beside it.
            Color.black.opacity(0.08).contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(form.title).type(.title).foregroundStyle(Color.theme(Theme.ink)).padding(.bottom, 14)
                    .accessibilityAddTraits(.isHeader)
                form.content
                if let problem = form.problem { Warning(problem).padding(.top, 14) }
                buttons.padding(.top, 18)
            }
            .padding(Self.margin)
            .frame(width: form.width, alignment: .leading)
            .floatingCard()
            .padding(.top, top).padding(.bottom, 14)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if let status = form.status {
                ProgressView().controlSize(.small)
                Text(status).type(.small).foregroundStyle(Color.theme(Theme.soft)).lineLimit(1)
            }
            Spacer(minLength: 0)
            button(isDefault: !form.isAtMain) {
                form.close()
            } label: {
                Text("Cancel")
            }.disabled(!form.canCancel)
            button(isDefault: form.isAtMain) {
                form.submit()
            } label: {
                HStack(spacing: 8) {
                    Text(form.mainTitle)
                    if let keys = form.mainKeys { Text(keys).opacity(0.7) }
                }
            }
            .disabled(!form.canSubmit)
        }
        .controlSize(.large)
    }

    /// The coloured one is the one that Return presses.
    @ViewBuilder private func button(isDefault: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        if isDefault {
            Button(action: action, label: label).buttonStyle(.borderedProminent)
        } else {
            Button(action: action, label: label).buttonStyle(.bordered)
        }
    }
}

/// A name with its field or button beside it.
struct FormRow<Content: View>: View {
    let name: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(name).type(.ui).foregroundStyle(Color.theme(Theme.soft)).frame(width: 66, alignment: .leading).accessibilityHidden(true)
            content
        }
        .frame(minHeight: 32)
    }
}

/// A line to type in.
struct FormField: View {
    let form: Form
    let stop: String
    let name: String
    let hint: String
    let text: () -> String
    let changed: (String) -> Void

    /// - Parameter text: asked for again each time, as words that were read while a letter was being
    ///   stored are from before it.
    init(
        form: Form, stop: String, name: String, hint: String = "", text: @autoclosure @escaping () -> String,
        changed: @escaping (String) -> Void
    ) {
        (self.form, self.stop, self.name, self.hint, self.text, self.changed) = (form, stop, name, hint, text, changed)
    }

    var body: some View {
        FormInput(form: form, stop: stop, name: name, hint: hint, text: text, changed: changed)
            .frame(height: 18).padding(.horizontal, 9).padding(.vertical, 6)
            .background(Color.theme(Theme.hover), in: RoundedRectangle(cornerRadius: Metrics.corner))
            .keyboardRing(form.focus == stop)
    }
}

/// Words that say what is so, under a field.
struct FormNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).type(.small).foregroundStyle(Color.theme(Theme.soft)).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A button that Tab stops at and Space presses.
struct FormButton: View {
    let form: Form
    let stop: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            form.go(to: stop)
            action()
        } label: {
            Text(title).type(.ui).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.theme(Theme.ink))
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(Color.theme(Theme.hover), in: RoundedRectangle(cornerRadius: Metrics.corner))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardRing(form.focus == stop)
    }
}

struct FormInput: NSViewRepresentable {
    let form: Form
    let stop: String
    let name: String
    let hint: String
    let text: () -> String
    let changed: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(form: form, stop: stop)
        field.delegate = context.coordinator
        field.makePlain(font: TypeStyle.ui.font)
        field.setAccessibilityLabel(name)
        field.stringValue = text()
        form.has(field, for: stop)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if field.placeholderAttributedString?.string != hint {
            field.setAccessibilityLabel(name)
            field.placeholderAttributedString = NSAttributedString(
                string: hint, attributes: [.font: TypeStyle.ui.font, .foregroundColor: Theme.faint])
        }
        context.coordinator.input = self
        context.coordinator.update(field)
    }

    final class Field: NSTextField {
        private weak var form: Form?
        private let stop: String

        init(form: Form, stop: String) {
            self.form = form
            self.stop = stop
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if form?.focus == stop { window?.makeFirstResponder(self) }
        }

        override func becomeFirstResponder() -> Bool {
            let does = super.becomeFirstResponder()
            if does { form?.came(to: stop) }
            return does
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var input: FormInput
        /// From when the words are handed over until they are stored. SwiftUI may come round in between,
        /// and what it would bring is from before the letter.
        private var isStoring = false

        init(_ input: FormInput) { self.input = input }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            isStoring = true
            input.changed(field.stringValue)
            isStoring = false
        }

        func update(_ field: NSTextField) {
            // Read in any case, or SwiftUI would not come round for the next change.
            let text = input.text()
            guard !isStoring, field.stringValue != text else { return }
            // Never while a letter is being composed, as with accents.
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let form = input.form
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): form.enter()
            case #selector(NSResponder.cancelOperation(_:)): form.close()
            case #selector(NSResponder.insertTab(_:)): form.move(1)
            case #selector(NSResponder.insertBacktab(_:)): form.move(-1)
            case #selector(NSResponder.moveDown(_:)): return form.arrow(1)
            case #selector(NSResponder.moveUp(_:)): return form.arrow(-1)
            default: return false
            }
            return true
        }
    }
}
