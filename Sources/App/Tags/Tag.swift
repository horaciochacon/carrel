import Design
import Kit
import Library

/// One tag with the classification it belongs to.
struct Tag: Hashable {
    let kind: TagKind
    let value: String

    static func == (one: Tag, other: Tag) -> Bool { one.kind.name == other.kind.name && one.value == other.value }
    func hash(into hasher: inout Hasher) {
        hasher.combine(kind.name)
        hasher.combine(value)
    }

    /// In the order of the classifications.
    static func of(_ paper: Paper, kinds: [TagKind]) -> [Tag] {
        kinds.flatMap { kind in (paper.properties[kind.name]?.values ?? []).map { Tag(kind: kind, value: $0) } }
    }

    /// The same as whether there are any, without making them, since a list asks for every row.
    static func isAny(on paper: Paper, kinds: [TagKind]) -> Bool {
        kinds.contains { paper.properties[$0.name]?.values.isEmpty == false }
    }

    /// How many papers have each tag.
    @MainActor static func counts(in workspace: Workspace) -> [Tag: Int] {
        let kinds = workspace.configuration.tags
        return workspace.catalogue.papers.reduce(into: [:]) { counts, paper in
            // Once for a paper, even if its note names the tag twice.
            for tag in Set(of(paper, kinds: kinds)) { counts[tag, default: 0] += 1 }
        }
    }

    /// Those of a classification that any paper has, in the user's order and then by name.
    @MainActor private static func used(_ kind: TagKind, in workspace: Workspace) -> [String] {
        let used = Set(workspace.catalogue.papers.flatMap { $0.properties[kind.name]?.values ?? [] })
        return kind.values.filter(used.contains)
            + used.subtracting(kind.values).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    @MainActor static func used(in workspace: Workspace) -> [Tag] {
        workspace.configuration.tags.flatMap { kind in used(kind, in: workspace).map { Tag(kind: kind, value: $0) } }
    }

    /// Those to choose from: the ones that the user has set, and any other that a paper has.
    @MainActor static func offered(in workspace: Workspace) -> [Tag] {
        workspace.configuration.tags.flatMap { kind in
            (kind.values + used(kind, in: workspace).filter { !kind.values.contains($0) }).map { Tag(kind: kind, value: $0) }
        }
    }

    var query: String { "\(kind.name):\"\(value)\"" }

    /// Lists the papers that have it.
    @MainActor func show(in workspace: Workspace) {
        workspace.showsCatalogue = true
        Shell.of(workspace).query = query
        workspace.focus = .catalogue
    }
}

extension TagKind {
    var chip: ChipColour {
        switch colour {
        case .violet: .violet
        case .teal: .teal
        case .orange: .orange
        case .blue: .blue
        case .pink: .pink
        case .green: .green
        case .grey: .grey
        }
    }
}
