import AppKit

/// Opening files in other programs.
enum Outside {
    /// Opens a text file with the user's own command, or else in the file's usual app.
    /// - Parameters:
    ///   - command: a program and what it needs before the file, with blanks between them; empty for none.
    ///   - usual: opens a file in its usual app, and says whether it could.
    /// - Returns: what the user has to be told, if anything.
    @concurrent nonisolated static func edit(
        _ file: URL, with command: String, usual: @MainActor @Sendable (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) async -> String? {
        let name = file.lastPathComponent
        var missing: String?
        if let (wanted, arguments) = words(of: command) {
            if let program = program(wanted) {
                guard let problem = run(program, arguments + [file.path]) else { return nil }
                // Opening the file elsewhere would only hide this from the user.
                if problem.contains("unsaved") || problem.contains(late) { return "\(name) was not opened. \(problem)" }
            } else {
                missing = "There is no program \(wanted), which the settings name under [editor], so \(name) opened in its usual app."
            }
        }
        // The command may work only now and then, as one that needs a terminal which is not there.
        return await usual(file) ? missing : "\(name) was not opened. No app could open it."
    }

    /// The program and what stands after it; nil when there is nothing.
    nonisolated static func words(of command: String) -> (program: String, arguments: [String])? {
        let words = command.split(whereSeparator: \.isWhitespace).map(String.init)
        return words.first.map { ($0, Array(words.dropFirst())) }
    }

    /// An app started from the Dock knows only the system's own folders, and not those where the user's
    /// programs mostly are.
    nonisolated private static var folders: [String] {
        let own = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin").path
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        return [own, "/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init)
    }

    /// - Parameter name: with a `/` in it, a path, which may begin with `~`.
    /// - Returns: nil when there is no such program.
    nonisolated static func program(_ name: String, in folders: [String] = folders) -> URL? {
        let places = name.contains("/") ? [(name as NSString).expandingTildeInPath] : folders.map { "\($0)/\(name)" }
        return places.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(filePath: $0) }
    }

    /// - Parameter limit: in seconds. A program that takes longer is stopped.
    /// - Returns: what it said when it failed.
    nonisolated static func run(_ program: URL, _ arguments: [String], limit: TimeInterval = 10) -> String? {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        // It may need others that are beside it, or where the user has theirs.
        environment["PATH"] = ([program.deletingLastPathComponent().path] + folders).joined(separator: ":")
        process.environment = environment
        // A file and not a pipe, which would stay open for as long as anything the program started is running.
        let errors = FileManager.default.temporaryDirectory.appending(path: "carrel-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: errors) }
        FileManager.default.createFile(atPath: errors.path, contents: nil)
        process.standardError = try? FileHandle(forWritingTo: errors)
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let end = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in end.signal() }
        do { try process.run() } catch { return error.localizedDescription }
        guard end.wait(timeout: .now() + limit) == .success else {
            process.terminate()
            // One that does not listen to that has to go all the same.
            if end.wait(timeout: .now() + 1) != .success { kill(process.processIdentifier, SIGKILL) }
            return "\(program.lastPathComponent) \(late)."
        }
        guard process.terminationStatus != 0 else { return nil }
        let words = ((try? String(contentsOf: errors, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? "\(program.lastPathComponent) did not work." : words
    }

    private static let late = "did not answer, so it was stopped"
}
