import AppKit
import Kit
import Library
import PDFKit
import SwiftUI

/// Pictures of the window in its main states, light and dark, for comparing with the design.
@MainActor enum Snapshot {
    struct Failure: LocalizedError { var errorDescription: String? { "The window could not be drawn." } }

    static func all(of library: URL, into folder: URL) async throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        for look in [NSAppearance.Name.aqua, .darkAqua] {
            // Something is typed for one of the pictures, which must not end up in the user's notes.
            let copy = FileManager.default.temporaryDirectory.appending(path: "carrel-snapshot-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: copy) }
            // Not the Mac's own copying, as a copied link leads back to the user's file.
            try LibraryCopy.make(of: library, at: copy)
            try LibraryCopy.check(copy)
            for (name, picture) in try await states(of: copy, look: look) {
                let file = folder.appending(path: "\(name)-\(look == .aqua ? "light" : "dark").png")
                try picture.write(to: file)
                files.append(file)
            }
        }
        return files
    }

    private static func states(of library: URL, look: NSAppearance.Name) async throws -> [(String, Data)] {
        var pictures: [(String, Data)] = []
        let controller = try await window(of: library, look: look)
        let workspace = controller.workspace
        let shell = Shell.of(workspace)
        func take(_ name: String) async throws {
            try await settle(controller)
            pictures.append((name, try picture(of: controller.window)))
        }
        let papers = workspace.catalogue.papers
        try await take("no-paper-open")
        for paper in papers.prefix(3) { workspace.open(paper.id) }
        if let first = papers.first(where: { !$0.thoughts.isEmpty }) {
            workspace.open(first.id, highlight: first.highlights.first?.id)
            try await take("window")
            workspace.focus = .panel
            try await take("panel-keyboard")
            workspace.run("write-thought")
            controller.catchUp()
            try await settle(controller)
            (controller.window.firstResponder as? NSTextView)?.insertText(
                " It also explains why the counts are low.", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await take("writing")
            workspace.undo.removeAllActions()
            workspace.focus = .reader
        }
        if let first = papers.first {
            workspace.open(first.id)
            workspace.run("set-tags")
            try await take("tags")
            shell.form?.close()
        }
        if let two = papers.first(where: { $0.parts.count > 1 }) {
            workspace.open(two.id)
            try await take("two-pdfs")
        }
        if let none = papers.first(where: { $0.parts.isEmpty }) {
            workspace.open(none.id)
            try await take("no-pdf")
        }
        workspace.focus = .catalogue
        controller.catchUp()
        workspace.list?.move(rows: 2)
        try await take("catalogue-keyboard")
        shell.focusSearch()
        shell.query = "town"
        try await take("search")
        shell.query = "zebra"
        try await take("nothing-found")
        shell.query = ""
        workspace.focus = .reader
        workspace.run("palette")
        try await take("palette")
        shell.palette.query = "to"
        try await take("palette-search")
        shell.palette.close()
        workspace.run("only-paper")
        try await take("only-the-paper")
        workspace.run("only-paper")
        workspace.notice = "The link leads to nobody2020here, which is not in the library."
        try await take("notice")

        let elsewhere = FileManager.default.temporaryDirectory.appending(path: "carrel-snapshot-\(UUID().uuidString)")
        let away = try await window(of: elsewhere, look: look)
        try await settle(away)
        pictures.append(("out-of-reach", try picture(of: away.window)))
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        let empty = try await window(of: elsewhere, look: look)
        try await settle(empty)
        pictures.append(("no-papers", try picture(of: empty.window)))

        let welcome = AppWindow(size: NSSize(width: 860, height: 560))
        welcome.appearance = NSAppearance(named: look)
        let hosting = NSHostingView(
            rootView: Welcome(suggestion: Welcome.suggestedLibrary, agree: { _ in nil }, chooseOther: { nil })
                // As in front, where the user sees it.
                .environment(\.controlActiveState, .key))
        hosting.safeAreaRegions = []
        welcome.contentView = hosting
        welcome.placeButtons()
        pictures.append(("welcome", try picture(of: welcome)))
        return pictures
    }

    private static func window(of library: URL, look: NSAppearance.Name) async throws -> WindowController {
        let workspace = Workspace(store: LibraryStore(root: library), features: features)
        let controller = WindowController(workspace: workspace, settingsFile: nil, isVisible: false)
        controller.window.appearance = NSAppearance(named: look)
        await workspace.restore(from: Data())
        return controller
    }

    /// Long enough for page counts and the palette, which come from other threads.
    private static func settle(_ controller: WindowController) async throws {
        for _ in 0..<12 {
            controller.catchUp()
            controller.window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    /// The whole window with its buttons, two dots to a point as on the Mac's own screen.
    static func picture(of window: NSWindow) throws -> Data {
        guard let view = window.contentView?.superview else { throw Failure() }
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard
            let image = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw Failure() }
        image.size = size
        func draw() { view.cacheDisplay(in: view.bounds, to: image) }
        // Never more than one is in the window.
        if let pages = view.all(PDFView.self).first { pages.withPictures(draw) } else { draw() }
        guard let data = image.representation(using: .png, properties: [:]) else { throw Failure() }
        return data
    }
}
