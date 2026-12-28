import Foundation
import Library

/// What comes back when the app opens again. Every field can be missing or wrong, since an
/// older version may have written it.
private struct SavedWorkspace: Codable {
    var tabs: [WorkspaceTab]
    /// Papers without a tab, with the place where each was left.
    var left: [WorkspaceTab]?
    /// The current tab's id.
    var current: String?
    var showsCatalogue, showsPanel: Bool?
}

extension SavedWorkspace {
    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        tabs = ((try? fields.decode([Readable<WorkspaceTab>].self, forKey: .tabs)) ?? []).compactMap(\.value)
        left = (try? fields.decode([Readable<WorkspaceTab>].self, forKey: .left))?.compactMap(\.value)
        current = try? fields.decode(String.self, forKey: .current)
        showsCatalogue = try? fields.decode(Bool.self, forKey: .showsCatalogue)
        showsPanel = try? fields.decode(Bool.self, forKey: .showsPanel)
    }
}

extension Workspace {
    /// The open tabs and side panels, to be kept until the app opens again.
    /// - Returns: nil when what was kept last time must stay: until `restore` has returned true
    ///   its tabs are missing here.
    public func saved() -> Data? {
        guard hasRestored else { return nil }
        func plain(_ tab: WorkspaceTab) -> WorkspaceTab {
            var tab = tab
            // JSON has no such numbers, and one of them would cost the user all the tabs.
            for (part, position) in tab.positions where position.y?.isFinite == false { tab.positions[part]?.y = nil }
            return tab
        }
        return try? JSONEncoder().encode(
            SavedWorkspace(
                tabs: tabs.map(plain), left: left.map(plain), current: current?.id, showsCatalogue: showsCatalogue, showsPanel: showsPanel))
    }

    /// Brings back what `saved` gave, once the library is read. Tabs whose paper or view is gone
    /// are left out. What the user did in the meantime stands: what they opened stays current, and
    /// neither the focus nor a side panel they changed moves.
    /// - Returns: false when the library is out of reach, and nothing was done because no paper
    ///   could be told from one that is gone. Keep `data` and try again once `catalogue.isRead`.
    @discardableResult
    public func restore(from data: Data) async -> Bool {
        await catalogue.loaded()
        guard catalogue.isRead else { return false }
        hasRestored = true
        guard let state = try? JSONDecoder().decode(SavedWorkspace.self, from: data) else { return true }
        let byUser = changedByUser
        // The user did none of what follows, so an open that still waits may take over.
        let before = attention
        defer { attention = before }

        var seen = Set(tabs.map(\.id))
        let back = state.tabs.compactMap(usable).filter { seen.insert($0.id).inserted }
        tabs = back + tabs
        seen.formUnion(left.map(\.id))
        left = (state.left ?? []).compactMap(usable).filter { seen.insert($0.id).inserted } + left
        if current == nil { current = tabs.first { $0.id == state.current } ?? tabs.first }
        if !byUser.contains(.catalogue), let shows = state.showsCatalogue { showsCatalogue = shows }
        if !byUser.contains(.panel), let shows = state.showsPanel { showsPanel = shows }
        if !byUser.contains(.focus) { focus = current == nil ? .catalogue : .reader }
        return true
    }

    private func usable(_ tab: WorkspaceTab) -> WorkspaceTab? {
        guard registry.view(tab.view) != nil else { return nil }
        guard let key = tab.paper else { return tab.view == WorkspaceTab.reader ? nil : tab }
        guard let paper = catalogue.paper(key) else { return nil }
        let parts = Set(paper.parts.map(\.id))
        var tab = tab
        if !parts.contains(tab.part ?? "") { tab.part = paper.parts.first?.id }
        tab.positions = tab.positions.filter { parts.contains($0.key) && $0.value.page >= 0 }
        return tab
    }
}
