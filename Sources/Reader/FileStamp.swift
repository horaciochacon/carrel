import Foundation

/// Tells one version of a file from another without reading it.
public struct FileStamp: Equatable, Sendable {
    let changed: Date
    let size: Int

    public init?(_ file: URL) {
        // A URL remembers what it was asked before.
        guard let values = try? FileManager.default.attributesOfItem(atPath: file.path),
            let changed = values[.modificationDate] as? Date, let size = values[.size] as? Int
        else { return nil }
        self.changed = changed
        self.size = size
    }

    /// Asked away from the interface, as the disk may be slow.
    @concurrent public static func of(_ file: URL) async -> FileStamp? { FileStamp(file) }
}
