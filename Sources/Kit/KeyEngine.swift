/// What a key press led to.
public enum KeyResult: Equatable, Sendable {
    /// A command's id, and the count typed before it.
    case run(String, Int?)
    /// The key is taken, and more are needed.
    case waiting
    /// Nothing is bound to it. Escape that cleared something also gives this: ask `isPending`
    /// first to tell the two apart.
    case none
}

/// Turns key presses into commands, the way Vim does: sequences such as `gg`, counts such as `5j`.
///
/// Nothing depends on time, so of two bindings where one begins the other only the shorter
/// would ever run. `KeyMap` refuses those.
public struct KeyEngine: Sendable {
    /// Far more than any paper has lines, and small enough to multiply.
    static let largestCount = 999_999

    private var commands: [Mode: [[Key]: String]] = [:]
    /// Every beginning of a longer sequence.
    private var beginnings: [Mode: Set<[Key]>] = [:]

    /// The keys for any mode that mean nothing in this one.
    private var silent: [Mode: Set<[Key]>] = [:]

    private var mode: Mode?
    private var pending: [Key] = []
    private var count: Int?

    public init(bindings: [KeyBinding]) {
        for binding in bindings where !binding.keys.isEmpty {
            commands[binding.mode, default: [:]][binding.keys] = binding.command
            for mode in binding.exceptIn { silent[mode, default: []].insert(binding.keys) }
            for length in 1..<binding.keys.count {
                beginnings[binding.mode, default: []].insert(Array(binding.keys.prefix(length)))
            }
        }
    }

    /// Whether a sequence or a count is half typed.
    public var isPending: Bool { !pending.isEmpty || count != nil }

    /// Forgets what is half typed, as when the user clicks somewhere else.
    public mutating func reset() {
        pending = []
        count = nil
    }

    public mutating func feed(_ k: Key, mode: Mode) -> KeyResult {
        if mode != self.mode { reset() }
        self.mode = mode
        if k == .escape, isPending {
            reset()
            return .none
        }
        if !pending.isEmpty {
            if let result = follow(pending + [k]) { return result }
            // The key does not go on with the sequence, so it begins something new.
            reset()
        }
        if let digit = k.digit, isCount(k, digit) {
            count = min((count ?? 0) * 10 + digit, Self.largestCount)
            return .waiting
        }
        if let result = follow([k]) { return result }
        reset()
        return .none
    }

    /// A digit that is bound runs its command, except that 0 always goes on with a count.
    private func isCount(_ key: Key, _ digit: Int) -> Bool {
        if digit == 0 { return count != nil }
        return command(for: [key]) == nil && !isBeginning([key])
    }

    private mutating func follow(_ keys: [Key]) -> KeyResult? {
        if let command = command(for: keys) {
            defer { reset() }
            return .run(command, count)
        }
        guard isBeginning(keys) else { return nil }
        pending = keys
        return .waiting
    }

    private func command(for keys: [Key]) -> String? {
        if let mode {
            if let own = commands[mode]?[keys] { return own }
            if silent[mode]?.contains(keys) == true { return nil }
        }
        return commands[.any]?[keys]
    }

    private func isBeginning(_ keys: [Key]) -> Bool {
        mode.flatMap { beginnings[$0]?.contains(keys) } == true || beginnings[.any]?.contains(keys) == true
    }
}
