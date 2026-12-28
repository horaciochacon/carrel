import AppKit
import Foundation
import Support
import Testing

@testable import App
@testable import Kit
@testable import Reader

extension AppTests {
    /// The file that the app makes shows what is usual. If a feature changes and the file does not, this fails.
    @Test func theNewFileShowsEverythingAsItIs() throws {
        let registry = FeatureRegistry(features)
        let fresh = Configuration.template(settings: registry.settings, commands: registry.commands)
        #expect(Configuration(fresh, settings: registry.settings).keys.isEmpty)
        // With every # taken away that stands before a setting.
        let all = fresh.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasPrefix("# ") && $0.contains(" = ") ? String($0.dropFirst(2)) : String($0) }.joined(separator: "\n")
        let own = Configuration(all, settings: registry.settings)
        #expect(own.problems.isEmpty, "\(own.problems)")
        #expect(own[ReaderSettings.width] == .full && own[ReaderSettings.highlight] == 1)
        #expect(own[AppSettings.appearance] == nil && own[AppSettings.automatic] && own[AppSettings.appendices] == 200)
        #expect(own.keys.count == registry.commands.flatMap(\.keys).count)
        let keys = KeyMap(commands: registry.commands, views: registry.views, user: own.keys)
        #expect(keys.problemsInFile.isEmpty && keys.problemsWithDefaults.isEmpty, "\(keys.problemsInFile)")
        for command in registry.commands { #expect(fresh.contains(command.id)) }
    }

    @Test func settingsApplyAtOnceAndAgainWhenTheyChange() async throws {
        let room = try await Room(settings: "[window]\nappearance = \"dark\"\n[keys.any]\nQ = \"close-tab\"")
        #expect(room.window.window.appearance?.name == .darkAqua)
        #expect(room.shell.keys.keys(for: "close-tab").first == "Q")
        let file = room.root.appending(path: "config.toml")
        try Data("[window]\nappearance = \"light\"".utf8).write(to: file)
        await room.window.readSettings()
        room.window.catchUp()
        #expect(room.window.window.appearance?.name == .aqua)
        #expect(room.shell.keys.keys(for: "close-tab").first == "x")
        try FileManager.default.removeItem(at: file)
        await room.window.readSettings()
        room.window.catchUp()
        #expect(room.window.window.appearance == nil)
    }

    @Test func settingsThatCannotBeReadStayAsTheyWere() async throws {
        let room = try await Room(settings: "[keys.any]\nQ = \"close-tab\"")
        let file = room.root.appending(path: "config.toml")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        await room.window.readSettings()
        #expect(room.shell.keys.keys(for: "close-tab").first == "Q")
        #expect(NoticeBar.texts(in: room.work).contains { $0.contains("settings could not be read") })
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        await room.window.readSettings()
        #expect(NoticeBar.texts(in: room.work).isEmpty)
        // An editor that empties the file first and then writes it.
        let text = try Data(contentsOf: file)
        try Data().write(to: file)
        // Not on the main thread, which may be busy for longer than the app waits.
        let writing = Task.detached {
            try await Task.sleep(for: .milliseconds(100))
            try text.write(to: file)
        }
        await room.window.readSettings()
        try await writing.value
        #expect(room.shell.keys.keys(for: "close-tab").first == "Q")
    }

    @Test func theFileIsMadeWhenItIsAskedForAndThenLeftAlone() async throws {
        let room = try await Room(settings: "")
        let file = room.root.appending(path: "config.toml")
        try FileManager.default.removeItem(at: file)
        room.press(",", .command)
        #expect(await room.eventually { room.edited == [file] })
        #expect(try String(contentsOf: file, encoding: .utf8).contains("# width = \"full\""))
        try Data("# mine".utf8).write(to: file)
        room.window.run("edit-settings")
        #expect(await room.eventually { room.edited.count == 2 })
        #expect(try String(contentsOf: file, encoding: .utf8) == "# mine")
    }

    @Test func settingsStandInTheMenuWithTheAppsName() async throws {
        let room = try await Room()
        let first = try #require(room.window.menu.items.first?.submenu)
        #expect(first.items.contains { ($0 as? CommandItem)?.command == "edit-settings" && $0.keyEquivalent == "," })
        #expect(room.window.menu.items.filter { $0.title == "Carrel" }.count == 1)
    }
}
