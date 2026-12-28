import Foundation

/// The file with what the user sets, on the disk. What it says is read by `Configuration`.
struct SettingsFile: Sendable {
    let url: URL

    /// Where other programs for the terminal have theirs.
    static var usual: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/carrel/config.toml") }

    /// An empty text when there is no file, and none when it cannot be read.
    typealias Contents = (text: String?, problem: String?)

    func read() -> Contents {
        do { return (String(decoding: try Data(contentsOf: url), as: UTF8.self), nil) } catch CocoaError.fileReadNoSuchFile {
            return ("", nil)
        } catch {
            return (nil, "The settings could not be read, so they stay as they were. \(error.localizedDescription)")
        }
    }

    @concurrent func readAway() async -> Contents { read() }

    /// Leaves one that is there as it is.
    /// - Returns: why it could not be made.
    @concurrent func make(with text: String) async -> String? {
        do {
            let folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // There completely or not at all.
            let new = folder.appending(path: ".carrel-\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: new) }
            try Data(text.utf8).write(to: new, options: .withoutOverwriting)
            try FileManager.default.moveItem(at: new, to: url)
            return nil
        } catch CocoaError.fileWriteFileExists { return nil } catch { return error.localizedDescription }
    }
}
