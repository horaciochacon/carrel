import Foundation

/// Zotero's own folder, where Carrel never writes: Zotero keeps a database of what is in it.
public enum Zotero {
    public static let folder = URL.homeDirectory.appending(path: "Zotero", directoryHint: .isDirectory)

    package static let database = "zotero.sqlite"

    /// Whether a file or folder, which need not be there yet, is or would be in it, or in a folder that
    /// Zotero keeps elsewhere.
    public static func holds(_ url: URL, zotero: URL = folder) -> Bool {
        if url.isInside(zotero) { return true }
        var place = url.standardizedFileURL.resolvingSymlinksInPath()
        while place.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: place.appending(path: database).path) { return true }
            place.deleteLastPathComponent()
        }
        return false
    }
}

extension URL {
    /// Whether it is that folder or in it, whatever links or capitals its path is written with.
    public func isInside(_ folder: URL) -> Bool { Self.names(self).starts(with: Self.names(folder)) }

    /// The Mac's disks take a name in capitals for the same.
    private static func names(_ url: URL) -> [String] {
        // Links are only followed as far as the path exists.
        var there = url.standardizedFileURL
        var rest: [String] = []
        while there.pathComponents.count > 1, !FileManager.default.fileExists(atPath: there.path) {
            rest.insert(there.lastPathComponent, at: 0)
            there.deleteLastPathComponent()
        }
        return (there.resolvingSymlinksInPath().standardizedFileURL.pathComponents + rest).map { $0.lowercased() }
    }
}
