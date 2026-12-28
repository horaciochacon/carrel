import AppKit
import Design
import Kit
import SwiftUI

/// The open tabs, between the two buttons that hide the side panels.
struct TabStrip: View {
    let workspace: Workspace
    /// Room for the window's own buttons, which are over the tabs while the catalogue is hidden.
    let leading: CGFloat

    private static let widest: CGFloat = 210
    private static let narrowest: CGFloat = 120
    private static let gap: CGFloat = 4

    var body: some View {
        let keys = Shell.of(workspace).keys
        HStack(spacing: Self.gap) {
            IconButton(
                "sidebar.left", label: workspace.showsCatalogue ? "Hide the catalogue" : "Show the catalogue",
                keys: keys.shownKeys(for: "toggle-catalogue")
            ) { workspace.showsCatalogue.toggle() }
            GeometryReader { room in tabs(in: room.size.width) }.frame(height: 31)
            IconButton(
                "sidebar.right", label: workspace.showsPanel ? "Hide the notes" : "Show the notes",
                keys: keys.shownKeys(for: "toggle-panel")
            ) { workspace.showsPanel.toggle() }
        }
        .padding(.leading, 10 + leading).padding(.trailing, 10)
        .frame(height: Metrics.topBar)
        .background { WindowHandle() }
        .background(Color.theme(Theme.side))
    }

    /// Tabs share the width there is. Once they would be too narrow to tell apart, they scroll.
    @ViewBuilder private func tabs(in width: CGFloat) -> some View {
        let tabs = workspace.tabs
        let count = CGFloat(max(tabs.count, 1))
        let share = (width - Self.gap * (count - 1)) / count
        let size = min(max(share, Self.narrowest), Self.widest)
        let row = HStack(spacing: Self.gap) {
            ForEach(tabs) { tab in
                let title = title(of: tab)
                // Beside the year stand the margins, the button and the gaps.
                let room = size - 12 - 6 - 19 - 8 - (title.year.map { TypeStyle.ui.width(of: $0) + 4 } ?? 0)
                TabButton(
                    name: Self.name(title.name, width: room), whole: title.name, year: title.year,
                    isCurrent: tab.id == workspace.current?.id,
                    open: {
                        workspace.current = fresh(tab); workspace.focus = .reader
                    },
                    close: { workspace.close(tab) }
                )
                .equatable().frame(width: size).id(tab.id)
            }
        }
        if share < Self.narrowest {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) { row }.scrollIndicators(.never)
                    .onChange(of: workspace.shown, initial: true) { scroll.scrollTo(workspace.current?.id) }
            }
        } else {
            row
        }
    }

    /// Without "et al." when that does not fit, before any of the name itself has to go.
    static func name(_ whole: String, width: CGFloat) -> String {
        guard whole.hasSuffix(" et al."), TypeStyle.ui.width(of: whole) > width else { return whole }
        return String(whole.dropLast(" et al.".count))
    }

    /// The tab as it is now, since the strip may be drawn from an earlier copy.
    private func fresh(_ tab: WorkspaceTab) -> WorkspaceTab? { workspace.tabs.first { $0.id == tab.id } }

    private func title(of tab: WorkspaceTab) -> (name: String, year: String?) {
        guard let key = tab.paper else { return (workspace.registry.view(tab.view)?.title ?? tab.view, nil) }
        guard let summary = workspace.catalogue.summary(key), !summary.shortAuthors.isEmpty else { return (key, nil) }
        return (summary.shortAuthors, summary.year.map(String.init))
    }
}

private struct TabButton: View, Equatable {
    let name: String
    let whole: String
    let year: String?
    let isCurrent: Bool
    let open: () -> Void
    let close: () -> Void

    /// What it does never changes, so that a page scrolled past does not draw the tabs again.
    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.name == other.name && one.whole == other.whole && one.year == other.year && one.isCurrent == other.isCurrent
    }

    private var title: String { [whole, year].compactMap(\.self).joined(separator: " ") }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 4) {
                    // Two papers of one author differ in the year, so a narrow tab shortens the name.
                    Text(name).lineLimit(1).truncationMode(.tail)
                    if let year { Text(year).fixedSize() }
                }
                .font(Font(TypeStyle.ui.font))
                .foregroundStyle(Color.theme(isCurrent ? Theme.ink : Theme.soft))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
            .accessibilityHint("Shows this tab")
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .medium)).foregroundStyle(Color.theme(Theme.faint))
                    .frame(width: 19, height: 19).ground(corner: 5)
            }
            .buttonStyle(.plain).accessibilityLabel("Close \(title)")
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(height: 31)
        .ground(isOn: isCurrent, on: Theme.tab)
    }
}

/// Empty room that moves the window, as a title bar does.
struct WindowHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
}
