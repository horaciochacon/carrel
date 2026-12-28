import AppKit
import Library
import SwiftUI

/// Everything one feature adds to the app. It may leave out any of the lists.
@MainActor public struct Feature {
    public var commands: [Command]
    public var panels: [PanelSection]
    public var views: [WorkspaceView]
    public var sources: [any Source]
    /// What the user can set in `config.toml`.
    public var settings: [AnySetting]
    /// Called once for each workspace, before anything is on show.
    public var start: (@MainActor (Workspace) -> Void)?

    public init(
        commands: [Command] = [], panels: [PanelSection] = [], views: [WorkspaceView] = [], sources: [any Source] = [],
        settings: [AnySetting] = [], start: (@MainActor (Workspace) -> Void)? = nil
    ) {
        self.commands = commands
        self.panels = panels
        self.views = views
        self.sources = sources
        self.settings = settings
        self.start = start
    }
}

/// A block in the right panel, about the paper being read.
@MainActor public struct PanelSection {
    public let id: String
    /// Lower is nearer the top.
    public let order: Int
    public let view: @MainActor (Paper, Workspace) -> AnyView

    public init(id: String, order: Int, view: @escaping @MainActor (Paper, Workspace) -> AnyView) {
        self.id = id
        self.order = order
        self.view = view
    }
}

/// A kind of tab, such as the reader.
@MainActor public struct WorkspaceView {
    /// What `WorkspaceTab.view` names.
    public let id: String
    /// What its tab says when it is not about one paper.
    public let title: String
    /// Which keys apply while it has the focus.
    public let mode: Mode
    /// Called once for each tab. The controller follows the tab's PDF itself: it is not made again
    /// when the user switches between a paper's PDFs. One not shown for long is let go, and made
    /// again from the tab's position.
    public let make: @MainActor (WorkspaceTab, Workspace) -> NSViewController

    /// - Parameter mode: nil for one of its own, named after the id. A view that is a list can
    ///   use `list` and has its keys at once.
    public init(
        id: String, title: String? = nil, mode: Mode? = nil,
        make: @escaping @MainActor (WorkspaceTab, Workspace) -> NSViewController
    ) {
        self.id = id
        self.title = title ?? id.capitalizedFirst
        self.mode = mode ?? Mode(id)
        self.make = make
    }
}
