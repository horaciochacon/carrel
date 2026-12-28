import Kit
import Library

/// What the catalogue lists: the papers with a tab first, then all others.
@MainActor enum CatalogueList {
    enum Item: Hashable {
        case openHeading, allHeading
        case paper(String)

        var paper: String? {
            if case .paper(let key) = self { return key }
            return nil
        }
    }

    /// - Parameter group: narrows only the lower part; what is open stays in sight.
    static func items(in workspace: Workspace, query: String, group: String?) -> [Item] {
        let found = workspace.catalogue.search(query, group: nil)
        let open = workspace.openPapers
        let isOpen = Set(open)
        let hits = Set(found.lazy.map(\.id).filter(isOpen.contains))
        let upper = open.filter(hits.contains)
        let lower = found.filter { !isOpen.contains($0.id) && (group.map($0.groups.contains) ?? true) }
        var items: [Item] = []
        if !upper.isEmpty { items = [.openHeading] + upper.map(Item.paper) }
        // The heading holds the group menu, so with a group chosen it stays when nothing is in it.
        if !lower.isEmpty || group != nil && !(upper.isEmpty && !query.isEmpty) {
            items.append(.allHeading)
            items += lower.map { .paper($0.id) }
        }
        return items
    }

    static func hasGroups(in workspace: Workspace) -> Bool { workspace.catalogue.papers.contains { !$0.groups.isEmpty } }

    static func groups(in workspace: Workspace) -> [String] {
        Set(workspace.catalogue.papers.flatMap(\.groups)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
