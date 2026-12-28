/// Keys that run a command in a mode.
public struct KeyBinding: Equatable, Sendable {
    public var mode: Mode
    /// Pressed one after the other.
    public var keys: [Key]
    /// A command's id.
    public var command: String
    /// Where the settings file says so; nil for a key that came with the command.
    public var line: Int?
    /// Modes where it does nothing, although it is for any mode.
    public var exceptIn: Set<Mode> = []

    public init(mode: Mode, keys: [Key], command: String, line: Int? = nil) {
        self.mode = mode
        self.keys = keys
        self.command = command
        self.line = line
    }

    /// `gg`, as the user writes it.
    var text: String { keys.map(\.description).joined() }
}

/// The keys in use: those that commands come with, changed by the user's own.
public struct KeyMap: Sendable {
    public private(set) var bindings: [KeyBinding] = []
    /// What was refused of the keys that commands come with, in words the user can act on.
    public private(set) var problemsWithDefaults: [String] = []
    /// What was refused of the user's own.
    public private(set) var problemsInFile: [SettingsProblem] = []

    /// - Parameter views: their modes can be used in the settings file, as can those of commands.
    @MainActor public init(commands: [Command], views: [WorkspaceView], user: [KeyBinding]) {
        for command in commands {
            for text in command.keys {
                do throws(KeyProblem) {
                    var new = KeyBinding(mode: command.mode, keys: try Key.sequence(text), command: command.id)
                    if new.keys.allSatisfy({ !$0.modifiers.contains(.command) }) { new.exceptIn = command.exceptIn }
                    if let same = bindings.first(where: { $0.mode == new.mode && $0.keys == new.keys }) {
                        problemsWithDefaults.append("\(Self.name(same)) and \(Self.name(new)) use the same keys. The first is used.")
                    } else {
                        add(new)
                    }
                } catch {
                    problemsWithDefaults.append("Keys of \(command.id): \(error.why)")
                }
            }
        }
        let known = Set(commands.map(\.id))
        let modes = Set(commands.map(\.mode) + views.map(\.mode)).subtracting(Mode.builtIn)
        for new in user {
            guard modes.contains(new.mode) || Mode.builtIn.contains(new.mode) else {
                let names = Mode.builtIn.map(\.name) + modes.map(\.name).sorted()
                refuse(new, "\(new.mode.name) is not a mode. Use \(names.joined(separator: ", ")).")
                continue
            }
            guard known.contains(new.command) else {
                refuse(new, "\(Self.name(new)): there is no command \(new.command).")
                continue
            }
            if let place = bindings.firstIndex(where: { $0.mode == new.mode && $0.keys == new.keys }) {
                bindings.remove(at: place)
            }
            add(new)
        }
    }

    /// A command's keys as text, the user's own before those it came with.
    public func keys(for command: String) -> [String] { bindings(for: command).map(\.text) }

    /// The keys to show beside a command's name.
    public func shownKeys(for command: String) -> String? { bindings(for: command).first.map { Key.shown($0.keys) } }

    public func bindings(for command: String) -> [KeyBinding] {
        let all = bindings.filter { $0.command == command }
        return all.filter { $0.line != nil } + all.filter { $0.line == nil }
    }

    private mutating func add(_ new: KeyBinding) {
        guard !new.keys.isEmpty else {
            refuse(new, "\(Self.name(new)): no key is given.")
            return
        }
        guard !new.keys.dropFirst().contains(.escape) else {
            refuse(new, "\(Self.name(new)): Escape ends a sequence, so it can only come first.")
            return
        }
        // Without a timeout, the longer of two could never be typed.
        if let other = bindings.first(where: { Self.meet($0.mode, new.mode) && Self.isBeginning($0.keys, new.keys) }) {
            let (short, long) = other.keys.count < new.keys.count ? (other, new) : (new, other)
            refuse(
                new,
                "\(Self.name(short)) is the beginning of \(Self.name(long)), so only one can work. \(Self.name(new)) is left out.")
            return
        }
        bindings.append(new)
    }

    private mutating func refuse(_ binding: KeyBinding, _ why: String) {
        if let line = binding.line {
            problemsInFile.append(SettingsProblem(line: line, why: why))
        } else {
            problemsWithDefaults.append(why)
        }
    }

    private static func name(_ binding: KeyBinding) -> String {
        "\(binding.mode.name) \(binding.text) (\(binding.command))"
    }

    private static func meet(_ one: Mode, _ other: Mode) -> Bool { one == other || one == .any || other == .any }

    /// Whether one of the two goes on where the other ends. Equal keys do not: a mode's own
    /// go before those for any mode.
    private static func isBeginning(_ one: [Key], _ other: [Key]) -> Bool {
        one.count != other.count && zip(one, other).allSatisfy { $0 == $1 }
    }
}
