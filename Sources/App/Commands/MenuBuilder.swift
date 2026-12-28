import AppKit
import Kit

/// A menu item that runs a command.
final class CommandItem: NSMenuItem {
    let command: String
    /// The keys as text, the same as in the palette.
    let keys: String?

    init(_ id: String, title: String, keys: KeyMap, target: AnyObject, action: Selector) {
        command = id
        self.keys = keys.shownKeys(for: id)
        super.init(title: title, action: action, keyEquivalent: "")
        self.target = target
        // Only a chord with Command can be a menu's own key: the Mac tries those first, even while
        // the user types, and `j` has to type a j then.
        // Keys without it stand beside the name as text.
        let bindings = keys.bindings(for: id).map(\.keys)
        let isOwn: ([Key]) -> Bool = { $0.count == 1 && $0[0].modifiers.contains(.command) && !Self.standard.contains($0[0]) }
        if let chord = bindings.first(where: isOwn)?.first {
            keyEquivalent = chord.character.lowercased()
            var flags: NSEvent.ModifierFlags = .command
            if chord.character.isUppercase { flags.insert(.shift) }
            if chord.modifiers.contains(.control) { flags.insert(.control) }
            if chord.modifiers.contains(.option) { flags.insert(.option) }
            keyEquivalentModifierMask = flags
        }
        if let other = bindings.first(where: { !isOwn($0) }) { badge = NSMenuItemBadge(string: Key.shown(other)) }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("Menus are made in code.") }

    /// Keys of the Mac's own items, which act on whatever text has the keyboard.
    private static let standard: Set<Key> = [
        Key("c", .command), Key("v", .command), Key("a", .command), Key("q", .command), Key("h", .command), Key("m", .command),
    ]
}

/// The menu bar. Every command stands in it once, in the menu it names or the one of its mode.
@MainActor enum MenuBuilder {
    /// The menu with the app's name, where every Mac app has its settings.
    static let own = "Carrel"
    private static let order = ["File", "Edit", "View", "Go", "Highlight", "Paper"]

    static func menu(for workspace: Workspace?, keys: KeyMap?, target: AnyObject, action: Selector) -> NSMenu {
        var menus: [(title: String, items: [NSMenuItem])] = order.map { ($0, []) }
        if let workspace, let keys {
            for command in workspace.registry.commands {
                let title = command.menu ?? title(of: command.mode)
                let item = CommandItem(command.id, title: command.title, keys: keys, target: target, action: action)
                if let place = menus.firstIndex(where: { $0.title == title }) {
                    menus[place].items.append(item)
                } else {
                    menus.append((title, [item]))
                }
            }
        }
        for place in menus.indices {
            switch menus[place].title {
            case "File":
                let close = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
                close.keyEquivalentModifierMask = [.command, .shift]
                menus[place].items += [close]
            case "Edit": menus[place].items += editing()
            case "View":
                let full = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
                full.keyEquivalentModifierMask = [.command, .control]
                menus[place].items += [.separator(), full]
            default: break
            }
        }
        let main = NSMenu()
        main.addItem(holding(app(menus.first { $0.title == own }?.items ?? [])))
        for menu in menus where !menu.items.isEmpty && menu.title != own { main.addItem(holding(submenu(menu.title, menu.items))) }
        let window = submenu(
            "Window",
            [
                NSMenuItem(title: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
                NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""),
            ])
        main.addItem(holding(window))
        return main
    }

    private static func title(of mode: Mode) -> String {
        switch mode {
        case .any: "Go"
        case .reader: "Read"
        case .select: "Select"
        case .list: "List"
        default: mode.name.capitalizedFirst
        }
    }

    private static func app(_ items: [NSMenuItem]) -> NSMenu {
        let others = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        return submenu(
            own,
            [
                NSMenuItem(title: "About Carrel", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""),
                .separator(),
            ] + (items.isEmpty ? [] : items + [.separator()]) + [
                NSMenuItem(title: "Hide Carrel", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"), others,
                NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""),
                .separator(),
                NSMenuItem(title: "Quit Carrel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
            ])
    }

    private static func editing() -> [NSMenuItem] {
        [
            .separator(),
            NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ]
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        return menu
    }

    private static func holding(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
