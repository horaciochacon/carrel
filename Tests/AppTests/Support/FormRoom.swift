import AppKit
import Kit
import Library
import Support
import Testing

@testable import App

extension Room {
    static let tab = "\t", backTab = "\u{19}"

    /// Runs a command that opens a form, and waits until it can be typed in.
    @discardableResult
    func form<Kind: Form>(_ command: String, as kind: Kind.Type = Kind.self) async throws -> Kind {
        window.run(command)
        #expect(await eventually { self.shell.form != nil })
        return try await formOnShow()
    }

    func formOnShow<Kind: Form>(as kind: Kind.Type = Kind.self) async throws -> Kind {
        #expect(await eventually { self.shell.form != nil && self.hasKeyboard })
        return try #require(shell.form as? Kind)
    }

    /// Whether the keyboard is where the form says: in a field, or with the form itself.
    var hasKeyboard: Bool {
        window.catchUp()
        guard let form = shell.form else { return false }
        return form.isAtText ? window.window.firstResponder is NSTextView : window.window.firstResponder is FormGround
    }

    /// The words of the field that has the keyboard.
    var field: String? { (window.window.firstResponder as? NSTextView)?.string }

    /// All letters at once, as from the clipboard.
    func paste(_ text: String) {
        let editor = window.window.firstResponder as? NSTextView
        editor?.insertText(text, replacementRange: editor?.selectedRange() ?? NSRange())
        window.catchUp()
    }

    /// The same in the place of what the field holds.
    func replaceField(with text: String) {
        (window.window.firstResponder as? NSTextView)?.selectAll(nil)
        paste(text)
    }

    /// A PDF somewhere outside the library.
    func pdf(_ name: String = "paper.pdf", pages: Int = 1, _ text: (Int) -> String) throws -> URL {
        let file = root.appending(path: "." + name)
        try SamplePDF.make(pages: pages, text: text).write(to: file)
        return file
    }

    /// Lets go of files over the window, as the Mac tells of it.
    @discardableResult
    func drop(_ files: [URL], at place: NSPoint = NSPoint(x: 640, y: 400)) -> Bool {
        let drag = Drag(files, at: place)
        guard window.window.draggingEntered(drag) == .copy else { return false }
        return window.window.performDragOperation(drag)
    }

    var folders: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: root.path))?.filter { !$0.hasPrefix(".") && $0 != "library.bib" } ?? [])
    }

    func paper(_ key: String) -> Paper? { work.catalogue.paper(key) }
}

@MainActor final class Drag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard

    init(_ files: [URL], at place: NSPoint) {
        draggingLocation = place
        draggingPasteboard = NSPasteboard.withUniqueName()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files.map { $0 as NSURL })
        super.init()
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    let draggingLocation: NSPoint
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}
