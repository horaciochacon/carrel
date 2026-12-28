import Foundation

/// What the app remembers between two runs, apart from the user's own files.
@MainActor struct Remembered {
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults) { self.defaults = defaults }

    /// The library folder the user agreed to; nil before that.
    var library: URL? {
        get { defaults.string(forKey: "library").map { URL(filePath: $0, directoryHint: .isDirectory) } }
        nonmutating set { defaults.set(newValue?.path, forKey: "library") }
    }

    /// The tabs and panels, as `Workspace.saved` gives them.
    var workspace: Data {
        get { defaults.data(forKey: "workspace") ?? Data() }
        nonmutating set { if newValue != defaults.data(forKey: "workspace") { defaults.set(newValue, forKey: "workspace") } }
    }

    /// Keys of the papers opened last, the latest first.
    var recent: [String] {
        get { defaults.stringArray(forKey: "recent") ?? [] }
        nonmutating set { if newValue != recent { defaults.set(newValue, forKey: "recent") } }
    }
}
