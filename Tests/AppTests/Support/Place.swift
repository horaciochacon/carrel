import AppKit
import Kit
import Library
import Support
import Synchronization
import Testing

@testable import App

/// The Mac writes settings to their file whenever it likes, also after a test has deleted it. These
/// are kept nowhere.
final class MemoryDefaults: UserDefaults {
    private let values = Mutex<[String: any Sendable]>([:])

    override func object(forKey name: String) -> Any? {
        let value = values.withLock { $0[name] }
        return value
    }
    override func string(forKey name: String) -> String? { object(forKey: name) as? String }
    override func data(forKey name: String) -> Data? { object(forKey: name) as? Data }
    override func stringArray(forKey name: String) -> [String]? { object(forKey: name) as? [String] }
    override func set(_ value: Any?, forKey name: String) {
        let new: (any Sendable)? =
            switch value {
            case let text as String: text
            case let data as Data: data
            case let list as [String]: list
            default: nil
            }
        values.withLock { $0[name] = new }
    }
}

/// A folder and a memory of its own, which leave nothing behind.
@MainActor final class Place {
    let name = "carrel-test-\(UUID().uuidString)"
    let folder: URL
    let remembered = Remembered(MemoryDefaults())

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: name)
    }

    func session() -> Session {
        Session(remembered: remembered, settingsFile: nil, features: features, isVisible: false, zotero: folder.appending(path: "Zotero"))
    }

    /// A session with a library of its own that has been read.
    func opened(papers: Int = 1) async throws -> Session {
        try SampleLibrary.make(papers: papers, highlightsEach: 2, in: folder)
        remembered.library = folder
        let session = session()
        session.start()
        #expect(await eventually { session.controller?.workspace.saved() != nil })
        return session
    }

    func subfolder(_ name: String) throws -> URL {
        let other = folder.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        return other
    }

    deinit {
        removeFolder(folder)
    }
}

@MainActor final class Answer {
    var asked = 0
    var last: LossQuestion?
    var isYes = false
}
