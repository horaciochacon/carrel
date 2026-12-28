import Foundation
import Support
import Testing

/// The app that `tools/speed` has built. Without it nothing here runs.
private let app = ProcessInfo.processInfo.environment["CARREL_APP"].map { URL(filePath: $0) }

/// The limits of the design, checked on the app as the user gets it, with 2,000 papers and 40,000
/// highlights. A median over its limit fails. The worst time is printed beside it.
@Suite(.serialized, .enabled(if: app != nil, "tools/speed runs these"))
struct SpeedTests {
    private static let runs = 5
    /// More of the launches that open a scan at once, as that is the closest to its limit.
    private static let launchesAtOnce = 10

    private static var expected: [SpeedReport.Expected] {
        // - Parameter more: from the run at rest, which opens the papers too.
        func each(_ name: String, _ papers: [String], _ limit: Double?, _ count: Int, more: Int = 0) -> [SpeedReport.Expected] {
            papers.map { .init(name: "\(name) (\($0))", limit: limit, count: count * runs + more) }
        }
        func one(_ name: String, _ limit: Double?, _ count: Int) -> [SpeedReport.Expected] {
            [.init(name: name, limit: limit, count: count * runs)]
        }
        func search(_ place: String) -> [SpeedReport.Expected] {
            [
                ("search, first letter", 4), ("search, a letter", 33), ("palette, opening", 4), ("palette, first letter", 4),
                ("palette, a letter", 33),
            ]
            .flatMap { one($0.0 + place, 50, $0.1) }
        }
        let kinds = ["small", "scanned", "340 pages", "300 highlights", "with appendix"]
        let texts = kinds.filter { $0 != "scanned" }
        return [
            // Milliseconds. Three launches in each round, those at once, and the one at rest.
            [.init(name: "launch", limit: 500, count: 3 * runs + launchesAtOnce + 1)],
            each("open the first PDF of all", ["small"], 150, 1, more: 1),
            each("open the first PDF of all", ["scanned", "340 pages"], 150, 1),
            [.init(name: "open a PDF at once (scanned)", limit: 150, count: launchesAtOnce)],
            each("open", Array(kinds.dropFirst()), 150, 1, more: 1), each("open again", kinds, 150, 5),
            one("switch tab, first time after a launch", 50, 9), one("switch tab", 50, 40), one("jump to a tab", 50, 40),
            one("go back to a tab put away", 150, 10), one("open appendix", 150, 1), one("switch PDF", 50, 20),
            search(""), one("scroll a step", 16, 150), one("scroll half a page", 16, 40), one("scroll half a page, all drawn", nil, 40),
            search(" with many highlights"),
            each("highlight", texts, 16, 12), each("highlight in the panel", texts, nil, 12),
            [
                .init(name: "memory in MB", limit: nil, count: 1), .init(name: "memory with ten tabs in MB", limit: nil, count: 1),
                .init(name: "memory with many tabs in MB", limit: nil, count: 1),
                .init(name: "processor at rest in percent", limit: 0.5, count: 1, mayBeZero: true),
            ],
        ].flatMap(\.self)
    }

    @Test func everythingIsWithinItsLimit() async throws {
        let app = try #require(app)
        let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = folder.appending(path: "library")
        let kinds = try SampleLibrary.makeKinds(papers: 2000, highlightsEach: 20, in: library)

        var report = SpeedReport()
        func measure(_ papers: [String], _ more: String...) async throws {
            let keys = ["--papers", papers.joined(separator: ","), "--tabs", kinds.tabs.joined(separator: ",")]
            let lines = try await run(app, ["--measure", "--library", library.path] + keys + more, in: folder)
            report.read(
                lines,
                calling: [
                    (kinds.small, "small"), (kinds.scanned, "scanned"), (kinds.long, "340 pages"), (kinds.marked, "300 highlights"),
                    (kinds.withAppendix, "with appendix"),
                ])
        }
        for _ in 0..<Self.runs {
            try await measure(kinds.all)
            try await measure([kinds.scanned], "--only", "first")
            try await measure([kinds.long], "--only", "first")
        }
        for _ in 0..<Self.launchesAtOnce { try await measure([kinds.scanned], "--only", "first", "--at-once") }
        try await measure(kinds.all, "--rest", "20")

        var load = [0.0, 0, 0]
        getloadavg(&load, 3)
        print("The Mac's load was \(load.map { String(format: "%.1f", $0) }.joined(separator: " ")) at the end.")
        print(Self.row("", "median", "worst", "limit", "times"))
        for measure in Self.expected {
            let times = report.times[measure.name] ?? []
            func text(_ time: Double?) -> String { time.map { String(format: "%.1f", $0) } ?? "-" }
            print(
                Self.row(
                    measure.name, text(SpeedReport.median(times)), text(times.max()), measure.limit.map { String(format: "%g", $0) } ?? "-",
                    "\(times.count)"))
        }
        for problem in report.problems(Self.expected) { Issue.record("\(problem)") }
    }

    @Test func theAppIsSmall() throws {
        let bundle = try #require(app).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        #expect(bundle.pathExtension == "app")
        let files = try #require(FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: [.fileSizeKey]))
        let size = files.compactMap { ($0 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } }.reduce(0, +)
        print("The app is \(String(format: "%.1f", Double(size) / 1_000_000)) MB. The limit is 20.")
        #expect(size > 0)
        #expect(size < 20_000_000)
    }

    private static func row(_ name: String, _ cells: String...) -> String {
        let padded = cells.map { String(repeating: " ", count: max(0, 9 - $0.count)) + $0 }.joined()
        return name.padding(toLength: 58, withPad: " ", startingAt: 0) + padded
    }

    /// - Returns: the lines it printed.
    private func run(_ app: URL, _ arguments: [String], in folder: URL) async throws -> [String] {
        let output = folder.appending(path: "output-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let process = Process()
        process.executableURL = app
        process.arguments = arguments
        process.standardOutput = try FileHandle(forWritingTo: output)
        // PDFKit writes remarks of its own there, which matter only when something went wrong.
        let errors = output.appendingPathExtension("errors")
        FileManager.default.createFile(atPath: errors.path, contents: nil)
        process.standardError = try FileHandle(forWritingTo: errors)
        let patience = Task {
            try await Task.sleep(for: .seconds(300))
            // It deletes its copy before it goes.
            process.terminate()
        }
        defer { patience.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        let why = (try? String(contentsOf: errors, encoding: .utf8)) ?? ""
        try #require(process.terminationStatus == 0, "the app stopped with an error, or was stopped after five minutes: \(why)")
        return try String(contentsOf: output, encoding: .utf8).split(separator: "\n").map(String.init)
    }
}
