/// Something the user can set in `config.toml`, with what it is as long as they do not.
///
/// A feature declares it once, lists it in `Feature.settings`, and reads it with
/// `workspace.configuration[setting]`. The file made by "Settings…" is written from these.
public struct Setting<Value: Sendable>: Sendable {
    /// The table and the name in it, as in `reader.width`.
    public let id: String
    public let standard: Value
    /// For the user, in one line.
    let about: String
    /// What it can be, as the user has to write it.
    let allowed: String
    /// `standard`, as the user would write it.
    let written: String
    /// nil for something it cannot be.
    let read: @Sendable (TOMLValue) -> Value?

    public init(
        _ id: String, _ standard: Value, about: String, allowed: String, written: String, read: @escaping @Sendable (TOMLValue) -> Value?
    ) {
        self.id = id
        self.standard = standard
        self.about = about
        self.allowed = allowed
        self.written = written
        self.read = read
    }

    /// One of several names, the first of which is the usual one.
    public init(_ id: String, oneOf choices: KeyValuePairs<String, Value>, about: String) {
        let choices = choices.map { ($0.key, $0.value) }
        let names = choices.map { TOML.quoted($0.0) }
        self.init(
            id, choices[0].1, about: about, allowed: names.dropLast().joined(separator: ", ") + " or " + names.last!, written: names[0]
        ) { value in
            guard case .text(let name) = value else { return nil }
            return choices.first { $0.0 == name.lowercased() }?.1
        }
    }
}

extension Setting where Value == Bool {
    public init(_ id: String, _ standard: Bool, about: String) {
        self.init(id, standard, about: about, allowed: "true or false", written: "\(standard)") { value in
            if case .flag(let flag) = value { flag } else { nil }
        }
    }
}

extension Setting where Value == Int {
    public init(_ id: String, _ standard: Int, in range: ClosedRange<Int>, about: String) {
        self.init(
            id, standard, about: about, allowed: "a whole number from \(range.lowerBound) to \(range.upperBound)", written: "\(standard)"
        ) { value in
            if case .whole(let number) = value, range.contains(number) { number } else { nil }
        }
    }
}

/// A setting whatever its type, for the list of all.
public struct AnySetting: Sendable {
    public let id: String
    let about: String
    let allowed: String
    let written: String
    let read: @Sendable (TOMLValue) -> (any Sendable)?

    public init<Value>(_ setting: Setting<Value>) {
        (id, about, allowed, written) = (setting.id, setting.about, setting.allowed, setting.written)
        read = { [read = setting.read] value in read(value).map { $0 as any Sendable } }
    }

    var section: String { String(id.prefix { $0 != "." }) }
    var name: String { String(id.drop { $0 != "." }.dropFirst()) }
}
