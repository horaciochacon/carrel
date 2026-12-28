import AppKit

extension NSEvent {
    /// A key as the keyboard sends it.
    /// - Parameters:
    ///   - bare: what the key types without its modifiers, where that is something else.
    ///   - window: the number of the one it goes to.
    ///   - isRepeat: as they come while a key is held down.
    public static func key(
        _ typed: String, bare: String? = nil, _ modifiers: ModifierFlags = [], type: EventType = .keyDown, isRepeat: Bool = false,
        in window: Int = 0
    ) -> NSEvent? {
        let bare = bare ?? typed
        let codes: [String: UInt16] = ["\u{1B}": 53, "\r": 36, "\t": 48, "\u{19}": 48, " ": 49, "\u{7F}": 51]
        return keyEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window, context: nil, characters: typed, charactersIgnoringModifiers: bare,
            isARepeat: isRepeat, keyCode: codes[bare] ?? 0)
    }
}

extension NSWindow {
    /// Presses one key after the other, each before the window has done anything else.
    public func press(_ keys: String) {
        for key in keys { NSEvent.key(String(key), in: windowNumber).map(sendEvent) }
    }
}
