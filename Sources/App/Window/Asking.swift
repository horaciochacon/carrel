import AppKit
import Kit

/// The Mac's own question for a `LossQuestion`. Return and Escape both leave things as they are, so
/// that whoever presses a key without reading loses nothing.
@MainActor enum Asking {
    /// - Returns: with the button that loses something as the first.
    static func alert(for question: LossQuestion) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = shortened(question.details)
        let act = alert.addButton(withTitle: question.button)
        act.hasDestructiveAction = true
        act.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\r"
        // A button has only one key, and Escape would do nothing now.
        alert.window.contentView?.addSubview(EscapeKey(presses: cancel))
        alert.window.initialFirstResponder = cancel
        return alert
    }

    static func ask(_ question: LossQuestion, over window: NSWindow) async -> Bool {
        await alert(for: question).beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    /// An alert grows with its words, and its buttons must not leave the screen.
    static func shortened(_ words: String, to most: Int = 700) -> String {
        guard words.count > most else { return words }
        return words.prefix(most).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    private final class EscapeKey: NSView {
        private weak var button: NSButton?

        init(presses button: NSButton) {
            self.button = button
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard Key(event: event) == .escape, let button else { return super.performKeyEquivalent(with: event) }
            button.performClick(nil)
            return true
        }
    }
}
