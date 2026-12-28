# Adding a feature

A feature is one value, a `Feature`, that lists its commands, panel sections, views and settings. [ARCHITECTURE.md](ARCHITECTURE.md) shows where it fits.

All four recipes put a feature in a new module, here called `Extras`. Do this once:

1. In `Package.swift`, add `module("Extras", ["Library", "Kit", "Design"]),` after the `PaperPanel` module, and `"Extras"` to the dependencies of the `App` target.
2. In `Sources/App/Features.swift`, add `import Extras` at the top and `ExtrasFeature.feature,` to the list.

Then make the file `Sources/Extras/ExtrasFeature.swift` with one of these in it.

## A setting

```swift
import Kit

public enum ExtrasFeature {
    static let limit = Setting("extras.limit", 10, in: 1...100, about: "How many are shown.")
    @MainActor public static let feature = Feature(settings: [AnySetting(limit)])
}
```

`workspace.configuration[ExtrasFeature.limit]` is what the user set, or 10. It is in the file that **Settings…** makes. A `Watch` that reads it runs again when it changes.

## A command

```swift
import Kit

public enum ExtrasFeature {
    @MainActor public static let feature = Feature(commands: [
        Command(
            id: "count-highlights", title: "Count Highlights", keys: ["gc"], menu: "Highlight",
            isAvailable: { $0.currentPaper != nil }
        ) { workspace, _ in
            workspace.notice = "\(workspace.currentPaper?.highlights.count ?? 0) highlights"
        }
    ])
}
```

It is in the menu and the palette, and `gc` runs it.

## A section in the right panel

```swift
import Kit
import SwiftUI

public enum ExtrasFeature {
    @MainActor public static let feature = Feature(panels: [
        // The details have order 0, the tags 10 and the highlights 20, so this comes after the tags.
        PanelSection(id: "groups", order: 15) { paper, _ in
            AnyView(Text("Groups: " + paper.groups.joined(separator: ", ")).padding(.top, 14))
        }
    ])
}
```

## A view in a tab of its own

```swift
import AppKit
import Kit
import SwiftUI

public enum ExtrasFeature {
    @MainActor public static let feature = Feature(
        commands: [
            Command(id: "show-years", title: "Show Years", menu: "View") { workspace, _ in workspace.open(view: "years") }
        ],
        views: [
            WorkspaceView(id: "years", title: "Years") { _, workspace in
                NSHostingController(rootView: Years(workspace: workspace))
            }
        ])
}

struct Years: View {
    let workspace: Workspace
    var body: some View {
        let years = Dictionary(grouping: workspace.catalogue.papers.compactMap(\.reference.year)) { $0 }
        List(years.keys.sorted(), id: \.self) { Text("\(String($0)): \(years[$0]?.count ?? 0)") }
    }
}
```

A feature can have commands, panels and views together. It gets all it needs through `Workspace`.
