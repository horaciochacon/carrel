import Foundation

/// Takes away a folder that a test made. A store that is not let go yet may write `library.bib` into
/// it meanwhile, and then the folder stays, so this tries again until it is gone.
public func removeFolder(_ folder: URL) {
    for _ in 0..<50 {
        try? FileManager.default.removeItem(at: folder)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        usleep(20_000)
    }
}

/// A folder of its own for one test, gone when the test lets go of this.
public final class TemporaryFolder: Sendable {
    public let url = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")

    public init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }

    deinit {
        // A test may have locked it.
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        removeFolder(url)
    }

    public func file(_ name: String) -> URL { url.appending(path: name) }

    public func file(_ data: Data, name: String = "main.pdf") throws -> URL {
        let file = file(name)
        try data.write(to: file)
        return file
    }

    public var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
}
