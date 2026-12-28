import AppKit
import Kit
import Observation
import SwiftUI

/// A few things to fill in or to agree to, in a small panel over the window. Tab goes from one stop to
/// the next, Return always does what the main button says, and Escape closes it.
///
/// Forms see to the keyboard themselves: the Mac's own Tab passes over buttons unless the user has
/// set it otherwise.
@MainActor @Observable class Form {
    struct Stop: Equatable {
        let id: String
        let isText: Bool

        static func text(_ id: String) -> Stop { Stop(id: id, isText: true) }
        /// Something that keys act on without typing: a choice, a list or a button.
        static func keys(_ id: String) -> Stop { Stop(id: id, isText: false) }
    }

    let title: String
    let workspace: Workspace
    private(set) var focus: String?
    /// What is wrong, in words for the user.
    var problem: String?
    /// Something is being done that cannot be stopped halfway.
    var isWorking = false

    @ObservationIgnored private var fields: [String: Held] = [:]
    private struct Held { weak var field: NSTextField? }
    /// Has the keyboard at a stop that is not a text field.
    @ObservationIgnored weak var ground: NSView?
    /// Takes the form away.
    @ObservationIgnored var closed: () -> Void = {}

    init(_ title: String, in workspace: Workspace) {
        self.title = title
        self.workspace = workspace
    }

    // MARK: What each form says

    /// Whether agreeing loses something. It then begins on Cancel, so that no key pressed without
    /// thinking does any harm.
    var isCareful: Bool { false }
    var stops: [Stop] { isCareful ? [.keys("cancel"), .keys("main")] : [] }
    var mainTitle: String { "OK" }
    var canSubmit: Bool { !isWorking }
    var width: CGFloat { 480 }
    /// What stands between the title and the buttons.
    var content: AnyView { AnyView(EmptyView()) }
    /// What is going on, beside the buttons.
    var status: String? { nil }
    func submit() {}
    /// What Return does. It is the main button's, unless a form begins somewhere safer.
    func enter() { if !isAtMain { close() } else if canSubmit { submit() } }
    /// Whether Return presses the main button now, which is the coloured one. The other is Cancel.
    var isAtMain: Bool { !isCareful || focus == "main" }
    /// Keys that press the main button from anywhere, to show on it.
    var mainKeys: String? { isCareful ? "⌘↩" : nil }
    /// A key at a stop that is not a text field.
    func press(_ key: Key, at stop: String) {
        guard isCareful else { return }
        if key.isSpace { enter() } else if key.isForward { go(to: "main") } else if key.isBack { go(to: "cancel") }
    }
    /// The up and down arrows in a text field.
    /// - Returns: whether the form has a use for them.
    func arrow(_ offset: Int) -> Bool { false }
    /// The user goes on to another stop.
    func left(_ stop: String) {}
    /// What the user has written or asked for here that is nowhere else yet, in words for them.
    var unfinished: String? { nil }
    /// Whatever is still running is not wanted any more.
    func stop() {}
    /// Whether Cancel may be pressed. One that does many things can end after the one it is at.
    var canCancel: Bool { !isWorking }
    /// The user is leaving, so what has not been begun waits for another time.
    func finishEarly() {}

    // MARK: Moving about

    var isAtText: Bool { stops.first { $0.id == focus }?.isText ?? false }

    func begin(at stop: String? = nil) { focus = stop ?? stops.first?.id }

    func close() {
        guard !isWorking else { return }
        stop()
        closed()
    }

    func move(_ offset: Int) {
        let stops = stops
        guard !stops.isEmpty else { return }
        let now = stops.firstIndex { $0.id == focus } ?? (offset > 0 ? -1 : 0)
        go(to: stops[((now + offset) % stops.count + stops.count) % stops.count].id)
    }

    func go(to stop: String) {
        let isThere = focus == stop
        came(to: stop)
        showKeyboard()
        // Sent back to it, the user writes something else there.
        if isThere, isAtText { fields[stop]?.field?.currentEditor()?.selectAll(nil) }
    }

    /// Also when the user clicked in a field.
    func came(to stop: String) {
        guard focus != stop else { return }
        let before = focus
        focus = stop
        if let before { left(before) }
    }

    /// Gives the keyboard to the stop. A field that is not there yet takes it when it comes, and what
    /// is typed until then waits for it.
    func showKeyboard() {
        guard let focus, isAtText else {
            if let ground { ground.window?.makeFirstResponder(ground) }
            return
        }
        guard let field = fields[focus]?.field, let window = field.window else {
            if !workspace.isExpectingText { workspace.expectText() }
            return
        }
        if field.currentEditor() == nil { window.makeFirstResponder(field) }
    }

    /// At once, as the next letter may come before SwiftUI does.
    func empty(_ stop: String) { fields[stop]?.field?.stringValue = "" }

    func has(_ field: NSTextField, for stop: String) { fields[stop] = Held(field: field) }

    /// A key that no text field has.
    /// - Returns: false when the field that now has the keyboard should get it.
    func take(_ key: Key) -> Bool {
        if key == .escape {
            close()
            return true
        }
        if isAtText {
            // The user clicked beside the field.
            showKeyboard()
            return false
        }
        switch key.character {
        case "\t": move(1)
        case "\u{19}": move(-1)
        case _ where key.isReturn: enter()
        default: if let focus, !isWorking { press(key, at: focus) }
        }
        return true
    }
}

extension Form {
    /// Does it, and closes when it is done. What goes wrong is said in the form, where the user can try again.
    func work(_ act: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        problem = nil
        Task {
            do {
                try await act()
                isWorking = false
                close()
            } catch {
                isWorking = false
                problem = error.localizedDescription
            }
        }
    }
}

extension Key {
    /// The arrows, and the letters that stand for them.
    var isForward: Bool { "jl\u{F701}\u{F703}".contains(character) && modifiers.isEmpty }
    var isBack: Bool { "hk\u{F700}\u{F702}".contains(character) && modifiers.isEmpty }
    var isReturn: Bool { character == "\r" }
    var isSpace: Bool { character == " " }
}

/// What the user has to be told, from one of the app's own steps.
struct Refusal: LocalizedError {
    let errorDescription: String?
    init(_ words: String) { errorDescription = words }
}

extension Workspace {
    /// Waits for what the user has just written. A paper must not be moved or taken away with words
    /// that are not in its files yet.
    func settle() async throws {
        let lost = await finish()
        if !lost.isEmpty { throw Refusal("Something is not saved yet, so nothing was changed. " + lost.joined(separator: " ")) }
    }
}
