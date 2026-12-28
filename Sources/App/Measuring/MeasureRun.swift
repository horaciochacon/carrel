import Foundation
import Synchronization

/// `--measure` as the user starts it. It makes the copy, starts the app once more to be measured on
/// it, and deletes it afterwards. The launch is that of the second app, which copies nothing.
enum MeasureRun {
    private static let pass = "started-by"

    /// - Returns: the exit status.
    static func run(_ options: Measure.Options, arguments: [String]) -> Int32 {
        let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-measure-\(UUID().uuidString)")
        let status = run(options, arguments: arguments, in: folder)
        do {
            try delete(folder)
            return status
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    /// - Throws: when anything stays behind.
    static func delete(_ folder: URL) throws {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            throw Measure.Failure("The copy of the library could not be deleted. It is in \(folder.path). \(error.localizedDescription)")
        }
    }

    private static func run(_ options: Measure.Options, arguments: [String], in folder: URL) -> Int32 {
        let stops = Stops()
        do {
            let copy = folder.appending(path: "library")
            try LibraryCopy.make(of: options.library, at: copy)
            try LibraryCopy.check(copy)
            try Data("\(getpid())".utf8).write(to: folder.appending(path: pass))
            // As after an earlier use of the app: library.bib is up to date, and the Mac has the papers'
            // small files at hand. The PDFs it has not.
            for more in [["--prepare"], []] {
                let status = try start(arguments.dropFirst() + ["--inside", folder.path] + more, stops)
                guard status == 0 else { return status }
            }
            return 0
        } catch {
            say(error)
            return 1
        }
    }

    static func say(_ error: any Error) {
        FileHandle.standardError.write(Data("Not measured. \(error.localizedDescription)\n".utf8))
    }

    /// The library that the second app may open, and the seconds it took to check it. These are no part
    /// of a launch, as the app of a user checks nothing.
    /// - Throws: unless the first app has made and checked it, so that nobody can name a folder of their own.
    static func library(inside folder: URL) throws -> (URL, checking: TimeInterval) {
        guard let id = try? String(contentsOf: folder.appending(path: pass), encoding: .utf8), id == "\(getppid())" else {
            throw Measure.Failure("--inside is only for Carrel itself.")
        }
        let library = folder.appending(path: "library")
        let start = Date()
        try LibraryCopy.check(library)
        return (library, Date().timeIntervalSince(start))
    }

    private static func start(_ arguments: [String], _ stops: Stops) throws -> Int32 {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = arguments
        guard try stops.run(process) else { return 1 }
        process.waitUntilExit()
        stops.over()
        return process.terminationReason == .exit ? process.terminationStatus : 1
    }

    /// Whoever stops this app means the second one too, and the copy has to go.
    private final class Stops: Sendable {
        private struct State {
            var isStopped = false
            var second: pid_t?
        }
        private let state = Mutex(State())
        private let sources: [any DispatchSourceSignal]

        init() {
            sources = [SIGTERM, SIGINT, SIGHUP].map { number in
                signal(number, SIG_IGN)
                return DispatchSource.makeSignalSource(signal: number, queue: .global())
            }
            for source in sources {
                source.setEventHandler { [weak self] in
                    self?.state.withLock { state in
                        state.isStopped = true
                        if let second = state.second { kill(second, SIGKILL) }
                    }
                }
                source.resume()
            }
        }

        /// - Returns: false when the user has stopped it already.
        func run(_ process: Process) throws -> Bool {
            try state.withLock { state in
                guard !state.isStopped else { return false }
                try process.run()
                state.second = process.processIdentifier
                return true
            }
        }

        func over() { state.withLock { $0.second = nil } }
    }
}
