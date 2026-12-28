import AppKit
import Design
import Kit
import SwiftUI

/// The box a thought is typed in. It is the Mac's own text view, so typing, spelling and undo
/// inside it are what the user knows from everywhere else.
struct ThoughtEditor: NSViewRepresentable {
    let place: Thoughts.Place
    let thoughts: Thoughts
    /// Here so that SwiftUI comes round when it changes. What the box gets is what is true by then.
    let text: String

    func makeCoordinator() -> Coordinator { Coordinator(place: place, thoughts: thoughts) }

    func makeNSView(context: Context) -> ThoughtBox {
        let box = ThoughtBox.make()
        box.delegate = context.coordinator
        box.string = text
        box.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        context.coordinator.shown = text
        box.isWanted = { [thoughts, place] in thoughts.writing == place }
        box.cameOrWent = { [thoughts, place] box in
            guard !thoughts.isOver else { return }
            if box.isGoing { thoughts.boxWent(box) } else { thoughts.boxCame(box, at: place) }
        }
        return box
    }

    func updateNSView(_ box: ThoughtBox, context: Context) {
        context.coordinator.update(box)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView box: ThoughtBox, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        return CGSize(width: width, height: box.height(forWidth: width))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let place: Thoughts.Place
        let thoughts: Thoughts
        /// What the box held before the latest change.
        var shown = ""
        /// From when the words are handed over until they are stored. SwiftUI may come round in between,
        /// and what it would bring is from before the letter.
        private var isStoring = false
        private let undo = UndoManager()

        init(place: Thoughts.Place, thoughts: Thoughts) {
            self.place = place
            self.thoughts = thoughts
        }

        func textDidChange(_ notification: Notification) {
            guard !thoughts.isOver, let box = notification.object as? ThoughtBox else { return }
            isStoring = true
            thoughts.typed(box.string, over: shown, at: place)
            isStoring = false
            shown = box.string
            box.invalidateIntrinsicContentSize()
            update(box)
        }

        /// Brings in what changed outside.
        func update(_ box: ThoughtBox) {
            guard !thoughts.isOver else { return }
            // Read in any case, or SwiftUI would not come round for the next change.
            let text = thoughts.text(at: place)
            // Never while a letter is being composed, as with accents or Japanese, and never while one
            // is being put in: nobody has heard of it yet, so it would be taken out again.
            guard !isStoring, !box.hasMarkedText(), !box.isChanging else { return }
            if box.string != text {
                let selection = box.selectedRange()
                box.string = text
                let length = (text as NSString).length
                box.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
                shown = text
                box.invalidateIntrinsicContentSize()
            }
            thoughts.shows(box)
        }

        func textDidEndEditing(_ notification: Notification) {
            guard !thoughts.isOver, thoughts.writing == place else { return }
            // Taken away, which is not the same as the user leaving it.
            if let box = notification.object as? ThoughtBox, box.isGoing { return box.cameOrWent(box) }
            thoughts.leave()
        }

        /// Its own, so that undoing letters does not mix with undoing highlights.
        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !thoughts.isOver, selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            thoughts.escape()
            return true
        }
    }
}

final class ThoughtBox: NSTextView {
    /// From just before the words change until everybody has heard of it.
    private(set) var isChanging = false
    private var isLeavingWindow = false
    /// Whether it is being taken away, or is gone. SwiftUI hides a view before it takes it out.
    var isGoing: Bool { isLeavingWindow || isHiddenOrHasHiddenAncestor }
    /// Told when it has the keyboard, and when it is taken away.
    var cameOrWent: (ThoughtBox) -> Void = { _ in }
    /// Whether the user is still writing here.
    var isWanted: () -> Bool = { true }

    /// A file dropped here is meant for the window. Its path would be of no use among the words.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        let ofFiles: Set<NSPasteboard.PasteboardType> = [.fileURL, .URL, NSPasteboard.PasteboardType("NSFilenamesPboardType")]
        return super.acceptableDragTypes.filter { !ofFiles.contains($0) }
    }

    override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        let does = super.shouldChangeText(in: range, replacementString: replacementString)
        isChanging = does
        return does
    }

    override func didChangeText() {
        isChanging = false
        super.didChangeText()
    }

    static func make() -> ThoughtBox {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        let box = ThoughtBox(frame: NSRect(x: 0, y: 0, width: 240, height: 20), textContainer: container)
        let style = TypeStyle.thought
        box.isRichText = false
        box.allowsUndo = true
        box.isContinuousSpellCheckingEnabled = true
        // The words go into a plain file as they are typed.
        box.isAutomaticQuoteSubstitutionEnabled = false
        box.isAutomaticDashSubstitutionEnabled = false
        box.isAutomaticTextReplacementEnabled = false
        box.drawsBackground = false
        box.textContainerInset = NSSize(width: 0, height: style.extraLeading / 2)
        let attributes = style.attributes(Theme.ink)
        box.typingAttributes = attributes
        box.defaultParagraphStyle = attributes[.paragraphStyle] as? NSParagraphStyle
        box.font = style.font
        box.textColor = Theme.ink
        box.insertionPointColor = Theme.link
        box.setAccessibilityLabel("Your thought")
        return box
    }

    /// As high as the same words outside the box, so that nothing moves when the box opens.
    func height(forWidth width: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer else { return 0 }
        if textContainer.size.width != width { textContainer.size.width = width }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer).height
        return ceil(max(used, TypeStyle.thought.lineHeight - TypeStyle.thought.extraLeading) + TypeStyle.thought.extraLeading)
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        isLeavingWindow = window == nil
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if window != nil { viewDidMoveToWindow() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A new row can be hidden for a moment. The keyboard waits until it is not.
        guard !isGoing else { return cameOrWent(self) }
        // Whoever asked for the box wants to type in it at once. The letters held back so far are
        // typed in it by the window meanwhile, and one of them may have ended it.
        guard isWanted(), let window, window.makeFirstResponder(self), window.firstResponder === self else { return }
        cameOrWent(self)
    }
}
