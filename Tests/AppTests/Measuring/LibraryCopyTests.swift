import CryptoKit
import Foundation
import Support
import Testing

@testable import App

/// `--measure` makes highlights, and none of them may reach the user's library, however that is linked together.
@Suite(.serialized) struct LibraryCopyTests {
    /// Where a link is.
    enum Link: CaseIterable { case none, library, paper, highlights }

    /// A library of two papers, with the real files elsewhere where `link` says so.
    private final class Place {
        let folder: URL
        /// What the user gives to the app.
        let library: URL
        let key = SampleLibrary.paper(0, highlights: 0).id

        init(_ link: Link) throws {
            let (files, key) = (FileManager.default, key)
            let folder = files.temporaryDirectory.appending(path: "carrel-links-\(UUID().uuidString)")
            let real = folder.appending(path: "real")
            try SampleLibrary.make(papers: 2, highlightsEach: 3, in: real)
            self.folder = folder
            var library = real
            func moveAway(_ item: URL, _ name: String) throws {
                let away = folder.appending(path: name)
                try files.moveItem(at: item, to: away)
                try files.createSymbolicLink(at: item, withDestinationURL: away)
            }
            switch link {
            case .none: break
            case .library:
                library = folder.appending(path: "link")
                try files.createSymbolicLink(at: library, withDestinationURL: real)
            case .paper: try moveAway(real.appending(path: key), "paper elsewhere")
            case .highlights: try moveAway(real.appending(path: "\(key)/highlights.json"), "highlights elsewhere.json")
            }
            self.library = library
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        /// Every file, folder and link with what it holds and when it changed.
        func digest() throws -> [String: String] {
            var digest: [String: String] = [:]
            let all = try #require(FileManager.default.enumerator(atPath: folder.path))
            for case let name as String in all {
                let path = folder.appending(path: name).path
                let facts = try FileManager.default.attributesOfItem(atPath: path)
                let holds =
                    switch facts[.type] as? FileAttributeType {
                    case .typeRegular: "\(SHA256.hash(data: try Data(contentsOf: URL(filePath: path))))"
                    case .typeSymbolicLink: try FileManager.default.destinationOfSymbolicLink(atPath: path)
                    default: "folder"
                    }
                digest[name] = "\(holds) \(facts[.modificationDate] ?? "") \(facts[.systemFileNumber] ?? "")"
            }
            return digest
        }
    }

    @Test(arguments: Link.allCases) func theCopyHasFilesOfItsOwn(_ link: Link) throws {
        let place = try Place(link)
        let before = try place.digest()
        #expect(before.count > 10)
        let copy = place.folder.appending(path: "copy")
        try LibraryCopy.make(of: place.library, at: copy)
        try LibraryCopy.check(copy)
        for name in ["entry.bib", "paper.json", "highlights.json", "main.pdf", "\(place.key).md"] {
            let file = copy.appending(path: "\(place.key)/\(name)")
            #expect(try Data(contentsOf: file) == Data(contentsOf: place.library.appending(path: "\(place.key)/\(name)")), "\(name)")
            try Data("changed".utf8).write(to: file)
        }
        try FileManager.default.removeItem(at: copy)
        #expect(try place.digest() == before)
    }

    @Test func aLinkInTheCopyStopsEverything() throws {
        let place = try Place(.highlights)
        #expect(throws: Measure.Failure.self) { try LibraryCopy.check(place.folder.appending(path: "real")) }
        #expect(throws: Measure.Failure.self) { try LibraryCopy.check(place.folder.appending(path: "nothing")) }
        #expect(throws: Measure.Failure.self) {
            try LibraryCopy.make(of: place.folder.appending(path: "nothing"), at: place.folder.appending(path: "copy"))
        }
        // Into itself, it would never end.
        #expect(throws: Measure.Failure.self) { try LibraryCopy.make(of: place.library, at: place.library.appending(path: "copy")) }
    }

    @Test func aLockedFileCanBeWrittenInTheCopy() throws {
        let place = try Place(.none)
        let name = "\(place.key)/highlights.json"
        let file = place.library.appending(path: name).path
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file) }
        let copy = place.folder.appending(path: "copy")
        try LibraryCopy.make(of: place.library, at: copy)
        try Data("changed".utf8).write(to: copy.appending(path: name))
        try FileManager.default.removeItem(at: copy)
    }

    /// Access rules are the user's. One that denies deleting would leave the copy behind.
    @Test func accessRulesAreNotCopied() throws {
        let place = try Place(.none)
        let file = place.library.appending(path: "\(place.key)/main.pdf").path
        func change(_ rule: String) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/chmod")
            process.arguments = [rule, "everyone deny delete,write", file]
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
        }
        try change("+a")
        defer { try? change("-a") }
        let copy = place.folder.appending(path: "copy")
        try LibraryCopy.make(of: place.library, at: copy)
        #expect(acl_get_file(copy.appending(path: "\(place.key)/main.pdf").path, ACL_TYPE_EXTENDED) == nil)
        try MeasureRun.delete(copy)
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test func aCopyThatCannotBeDeletedIsAnError() throws {
        let place = try Place(.none)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: place.library.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: place.library.path) }
        #expect(throws: Measure.Failure.self) { try MeasureRun.delete(place.library) }
        // One that was never made is no trouble.
        try MeasureRun.delete(place.folder.appending(path: "nothing"))
    }

    /// Also when the folder is said to be made by the app.
    @Test func theSecondAppChecksTheCopyToo() throws {
        let place = try Place(.highlights)
        let inside = place.folder.appending(path: "inside")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: place.library, to: inside.appending(path: "library"))
        try Data("\(getppid())".utf8).write(to: inside.appending(path: "started-by"))
        #expect(throws: Measure.Failure.self) { try MeasureRun.library(inside: inside) }
    }

    // MARK: The app itself

    /// Built beside the tests.
    private static let app = Bundle(for: Place.self).bundleURL.deletingLastPathComponent().appending(path: "Carrel")

    private static func measure(_ arguments: [String]) async throws -> (status: Int32, output: String, errors: String) {
        let process = Process()
        process.executableURL = app
        process.arguments = ["--measure"] + arguments
        let (output, errors) = (Pipe(), Pipe())
        (process.standardOutput, process.standardError) = (output, errors)
        try process.run()
        async let said = output.fileHandleForReading.readToEnd()
        async let complained = errors.fileHandleForReading.readToEnd()
        let texts = try await (said, complained)
        process.waitUntilExit()
        return (
            process.terminationStatus, String(decoding: texts.0 ?? Data(), as: UTF8.self),
            String(decoding: texts.1 ?? Data(), as: UTF8.self)
        )
    }

    /// The whole way, with highlights made and saved.
    @Test(arguments: Link.allCases) func measuringLeavesTheLibraryAsItIs(_ link: Link) async throws {
        let place = try Place(link)
        let before = try place.digest()
        let (status, output, errors) = try await Self.measure([
            "--library", place.library.path, "--papers", place.key, "--only", "highlights",
        ])
        #expect(status == 0, "\(errors)")
        // It did make them.
        #expect(output.contains("highlight in the panel \(place.key)\t"))
        #expect(try place.digest() == before)
    }

    @Test func whatCannotBeTimedIsAnError() async throws {
        let place = try Place(.none)
        let twice = try await Self.measure(["--library", place.library.path, "--papers", "\(place.key),\(place.key)", "--only", "first"])
        #expect(twice.status != 0 && twice.errors.contains("on show already"))
        // Ten tabs need ten papers.
        let few = try await Self.measure(["--library", place.library.path, "--only", "tabs"])
        #expect(few.status != 0 && few.errors.contains("Ten papers"))
    }

    /// Only the app itself says that a folder is a copy.
    @Test func nobodyElseCanNameTheCopy() async throws {
        let place = try Place(.none)
        try Data("1".utf8).write(to: place.folder.appending(path: "started-by"))
        let before = try place.digest()
        let result = try await Self.measure(["--library", place.library.path, "--inside", place.folder.path])
        #expect(result.status != 0 && result.output.isEmpty)
        #expect(try place.digest() == before)
    }
}
