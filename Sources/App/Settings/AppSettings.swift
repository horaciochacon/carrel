import AppKit
import Kit
import Library

/// What the user can set about the window, what comes by itself, and their library.
@MainActor enum AppSettings {
    static let appearance = Setting<NSAppearance.Name?>(
        "window.appearance", oneOf: ["system": nil, "light": .aqua, "dark": .darkAqua], about: "Light or dark, or as the Mac is.")
    static let automatic = Setting(
        "downloads.automatic", true, about: "Whether a paper gets its open PDF and appendices by itself, when you add it or first open it.")
    static let appendices = Setting(
        "downloads.appendices-mb", 200, in: 0...100_000,
        about: "How many MB of appendices come by themselves for one paper. The rest waits for a click.")

    static let zotero = Setting(
        "zotero.folder", Zotero.folder, about: "Where Zotero keeps its library. Carrel only reads it.",
        allowed: "a folder in quotes, such as \"~/Zotero\"", written: "\"~/Zotero\""
    ) { value in
        guard case .text(let text) = value else { return nil }
        let path = (text as NSString).expandingTildeInPath
        return path.hasPrefix("/") ? URL(filePath: path, directoryHint: .isDirectory) : nil
    }

    static let editor = Setting(
        "editor.command", "",
        about:
            "What opens text files: notes, references and this one. It has to open a window by itself, so not a program that runs in a terminal.",
        allowed: "a program in quotes, and what it needs before the file, such as \"open -a TextEdit\"; empty for each file's usual app",
        written: "\"\""
    ) { value in
        if case .text(let text) = value { text } else { nil }
    }

    static let all = [
        AnySetting(appearance), AnySetting(automatic), AnySetting(appendices), AnySetting(LibraryAccess.proxy), AnySetting(zotero),
        AnySetting(editor),
    ]
}
