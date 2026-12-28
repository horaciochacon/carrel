import Foundation
import Library

/// Makes a PDF of a Word file with LibreOffice, if the user has it, without a window.
///
/// The file comes from the internet. While it is open, LibreOffice has no network and cannot write to
/// the user's folders or programs, or to other disks. Macros do not run, as it starts with settings of its own.
public struct WordConverter: Sendable {
    /// Both in a folder of their own, which the caller deletes.
    public struct Converted: Sendable {
        public let folder: URL
        public let pdf: URL
        /// The Word file with a name that says what it is.
        public let original: URL
    }

    private let make: @Sendable (_ word: URL, _ folder: URL) async throws -> Void

    /// - Parameter make: puts a PDF with the name of the Word file into the folder.
    public init(make: @escaping @Sendable (_ word: URL, _ folder: URL) async throws -> Void) { self.make = make }

    /// Every kind that is text and not a table or slides.
    public static let types: Set<String> = PaperFiles.originalTypes
    public static func isWord(_ name: String) -> Bool { types.contains((name as NSString).pathExtension.lowercased()) }

    /// Whether it is what its name says, and not a page with an excuse.
    static func isWhole(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: 5)) ?? Data()
        return [Data([0x50, 0x4B, 3, 4]), Data([0xD0, 0xCF, 0x11, 0xE0]), Data(#"{\rtf"#.utf8)].contains { start.starts(with: $0) }
    }

    /// - Parameter type: `docx` or another of `types`, since a file that was fetched has no name yet.
    /// - Returns: nil when no PDF came of it.
    @concurrent public func convert(_ file: URL, type: String) async -> Converted? {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "carrel-word-\(UUID().uuidString)", directoryHint: .isDirectory)
        let done = Converted(
            folder: folder, pdf: folder.appending(path: "document.pdf"), original: folder.appending(path: "document.\(type.lowercased())"))
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            try files.copyItem(at: file, to: done.original)
            try await make(done.original, folder)
            guard OpenPapers.reading(done.pdf) != nil else { throw CocoaError(.fileReadCorruptFile) }
            return done
        } catch {
            try? files.removeItem(at: folder)
            return nil
        }
    }

    // MARK: LibreOffice

    /// Looked for each time, since the user may install it while the app is open.
    public static func installed() -> WordConverter? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let places = [URL(filePath: "/Applications"), home.appending(path: "Applications")]
        guard
            let program = places.map({ $0.appending(path: "LibreOffice.app/Contents/MacOS/soffice") })
                .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
        else { return nil }
        return WordConverter { word, folder in
            // Settings of its own, so that it neither changes the user's nor minds that they have it open.
            let profile = folder.appending(path: "settings", directoryHint: .isDirectory)
            try await runGuarded(
                program,
                [
                    "-env:UserInstallation=\(profile.absoluteString)", "--headless", "--norestore", "--nologo", "--nodefault",
                    "--convert-to", "pdf:writer_pdf_Export", "--outdir", folder.path, word.path,
                ])
        }
    }

    /// Without the network, not even to look up a name, and without a way to change the user's files or programs.
    private static let rules = """
        (version 1)(allow default)
        (deny network-outbound (remote ip) (literal "/private/var/run/mDNSResponder"))
        (deny file-write* (subpath (param "HOME")) (subpath "/Users") (subpath "/Volumes") (subpath "/Applications") (subpath "/opt"))
        """

    static func runGuarded(_ program: URL, _ arguments: [String]) async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        try await run(URL(filePath: "/usr/bin/sandbox-exec"), ["-D", "HOME=\(home)", "-p", rules, program.path] + arguments)
    }

    /// - Parameter limit: in seconds. A file that takes longer is given up.
    static func run(_ program: URL, _ arguments: [String], limit: TimeInterval = 120) async throws {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let handle = Running(process)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (end: CheckedContinuation<Void, any Error>) in
                process.terminationHandler = { _ in end.resume() }
                do { try handle.start() } catch {
                    process.terminationHandler = nil
                    end.resume(throwing: error)
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) { handle.stop() }
            }
        } onCancel: {
            handle.stop()
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw CocoaError(.executableRuntimeMismatch) }
    }

    /// `Process` may be stopped from any thread, but not before it has started.
    private final class Running: @unchecked Sendable {
        private let process: Process
        private let lock = NSLock()
        private var isStopped = false
        init(_ process: Process) { self.process = process }

        func start() throws {
            try lock.withLock {
                if isStopped { throw CancellationError() }
                try process.run()
            }
        }

        func stop() {
            lock.withLock {
                isStopped = true
                if process.isRunning { process.terminate() }
            }
            // One that does not listen to that has to go all the same, or nobody would hear of its end.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
                lock.withLock { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
            }
        }
    }
}
