import Library

/// All features joined. Where two use the same id, the first keeps it and the clash is a problem.
@MainActor public struct FeatureRegistry {
    public let commands: [Command]
    /// From top to bottom; those with the same `order` as they were registered.
    public let panels: [PanelSection]
    public let views: [WorkspaceView]
    public let sources: [any Source]
    public let settings: [AnySetting]
    public let problems: [String]

    private let commandsByID: [String: Command]

    public init(_ features: [Feature]) {
        var problems: [String] = []
        func unique<Item>(_ items: [Item], _ kind: String, id: (Item) -> String, name: (Item) -> String) -> [Item] {
            var first: [String: Item] = [:], kept: [Item] = []
            // A loop, as Swift 6.3 does not let a closure use `id` and `name` here.
            for item in items {
                if let other = first[id(item)] {
                    problems.append(
                        "Two \(kind) have the id \(id(item)): \"\(name(other))\" and \"\(name(item))\". Only the first is used.")
                } else {
                    first[id(item)] = item
                    kept.append(item)
                }
            }
            return kept
        }
        commands = unique(features.flatMap(\.commands), "commands", id: { $0.id }, name: { $0.title })
        panels = unique(features.flatMap(\.panels), "panel sections", id: { $0.id }, name: { $0.id })
            .enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element)
        views = unique(features.flatMap(\.views), "views", id: { $0.id }, name: { $0.id })
        sources = unique(features.flatMap(\.sources), "sources", id: { $0.id }, name: { $0.id })
        settings = unique(features.flatMap(\.settings), "settings", id: { $0.id }, name: { $0.about })
        commandsByID = Dictionary(uniqueKeysWithValues: commands.map { ($0.id, $0) })
        self.problems = problems
    }

    public func command(_ id: String) -> Command? { commandsByID[id] }
    public func view(_ id: String) -> WorkspaceView? { views.first { $0.id == id } }
}
