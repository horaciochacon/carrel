/// What the user's `config.toml` says. Whatever it leaves out, or says wrongly, is as usual.
public struct Configuration: Sendable {
    private var values: [String: any Sendable] = [:]
    /// The user's own keys, from the tables `[keys.reader]` and so on. Which commands and modes
    /// there are is not known here; `KeyMap` checks that.
    public private(set) var keys: [KeyBinding] = []
    public private(set) var problems: [SettingsProblem] = []
    /// The ways to classify papers, in the order they are shown.
    public private(set) var tags = TagKind.standard

    /// Everything as usual.
    public init() {}

    public init(_ text: String, settings: [AnySetting]) {
        let (entries, unread) = TOML.read(text)
        problems = unread
        let byID = Dictionary(settings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var lineOf: [String: Int] = [:]
        var unknown: Set<String> = []
        var tagSettings = TagSettings()
        defer { tags = tagSettings.shown }
        for entry in entries {
            func report(_ why: String) { problems.append(SettingsProblem(line: entry.line, why: why)) }
            let id = entry.path.joined(separator: ".")
            var name = id
            if entry.path[0] == "keys" {
                guard entry.path.count == 3, case .text(let command) = entry.value else {
                    report(
                        "keys stand in a table for their mode, as in [keys.reader], with a command in quotes: \"J\" = \"half-page-down\".")
                    continue
                }
                do throws(KeyProblem) {
                    let new = KeyBinding(
                        mode: Mode(entry.path[1]), keys: try Key.sequence(entry.path[2]), command: command, line: entry.line)
                    keys.append(new)
                    // Written another way, as <Esc> and <Escape>, they are still the same keys.
                    name = "keys.\(new.mode.name).\(new.text)"
                } catch {
                    report(error.why)
                    continue
                }
            } else if entry.path[0] == "tags" {
                do throws(TagSettings.Wrong) { try tagSettings.set(entry.path, to: entry.value) } catch {
                    report(error.why)
                    continue
                }
            } else if let setting = byID[id], entry.path.count == 2 {
                guard let value = setting.read(entry.value) else {
                    report("\(id) can be \(setting.allowed). It stays \(values[id] == nil ? setting.written : "as before").")
                    continue
                }
                values[id] = value
            } else {
                let there = settings.filter { $0.section == entry.path[0] }.map(\.name)
                if !there.isEmpty {
                    report("there is no setting \(id). [\(entry.path[0])] can have \(there.joined(separator: ", ")).")
                } else if unknown.insert(entry.path[0]).inserted {
                    // Once, and not for every line in it.
                    report(
                        "there is no setting \(id). The tables are \((Self.sections(settings) + ["keys", "tags"]).map { "[\($0)]" }.joined(separator: ", "))."
                    )
                }
                continue
            }
            if let earlier = lineOf.updateValue(entry.line, forKey: name) {
                report("\(entry.path.last ?? id) is already set on line \(earlier). This line is used.")
            }
        }
    }

    public subscript<Value>(setting: Setting<Value>) -> Value { values[setting.id] as? Value ?? setting.standard }

    private static func sections(_ settings: [AnySetting]) -> [String] {
        settings.reduce(into: []) { if !$0.contains($1.section) { $0.append($1.section) } }
    }

    /// A file that changes nothing yet, and shows everything that can be set.
    @MainActor public static func template(settings: [AnySetting], commands: [Command]) -> String {
        var lines = [
            "# Settings for Carrel.",
            "#",
            "# Take the # from the start of a line to change that setting. The rest stays as usual.",
            "# Carrel reads this file again whenever you come back to its window.",
        ]
        for section in sections(settings) {
            lines += ["", "[\(section)]"]
            for setting in settings where setting.section == section {
                lines += ["", "# \(setting.about)", "# Can be \(setting.allowed).", "# \(setting.name) = \(setting.written)"]
            }
        }
        lines += TagSettings.template
        lines += [
            "", "# Keys, in one table for each mode. Those of a mode go before those for any mode.",
            "# A key you set replaces what it did there. <C-x> is Control, <A-x> Option and <D-x> Command with x.",
        ]
        let modes = commands.reduce(into: Mode.builtIn) { if !$0.contains($1.mode) { $0.append($1.mode) } }
        for mode in modes {
            let own = commands.filter { $0.mode == mode }
            lines += ["", "[keys.\(mode.name)]"]
            lines += own.flatMap { command in command.keys.map { "# \(TOML.quoted($0)) = \"\(command.id)\"" } }
            let bare = own.filter(\.keys.isEmpty).map(\.id)
            if !bare.isEmpty { lines += ["# These have no key yet:"] + bare.map { "#   \($0)" } }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
