import Foundation
import PDFKit
import Support
import Synchronization
import Testing

@testable import Sources

@Suite(.serialized) struct WordConverterTests {
    @Test(.enabled(if: WordConverter.installed() != nil)) func libreOfficeMakesAPDF() async throws {
        let
            page = try temporaryFile(
                Data("<p>Rivers and towns</p><table><tr><td>Lima</td><td>42</td></tr></table>".utf8), name: "page.tmp"),
            word = page.appendingPathExtension("docx")
        defer { removeFolder(page.deletingLastPathComponent()) }
        try await WordConverter.run(
            URL(filePath: "/usr/bin/textutil"), ["-format", "html", "-convert", "docx", "-output", word.path, page.path])
        #expect(WordConverter.isWhole(word))
        let converter = try #require(WordConverter.installed())
        let done = try #require(await converter.convert(word, type: "DOCX"))
        defer { try? FileManager.default.removeItem(at: done.folder) }
        let text = PDFDocument(url: done.pdf)?.string ?? ""
        #expect(text.contains("Rivers and towns") && text.contains("Lima") && text.contains("42"))
        #expect(
            done.original.lastPathComponent == "document.docx"
                && FileManager.default.contentsEqual(atPath: done.original.path, andPath: word.path))
    }

    /// It fails, or says that all went well and there is no PDF, or a page with an excuse.
    @Test(arguments: [0, 1, 2]) func aFailureLeavesNothingBehind(_ way: Int) async throws {
        struct Failure: Error {}
        let word = try temporaryFile(Data("x".utf8), name: "word.tmp"), used = Mutex<URL?>(nil)
        defer { removeFolder(word.deletingLastPathComponent()) }
        let converter = WordConverter { _, folder in
            used.withLock { $0 = folder }
            if way == 0 { throw Failure() }
            if way == 1 { try Data("<html>".utf8).write(to: folder.appending(path: "document.pdf")) }
        }
        #expect(await converter.convert(word, type: "docx") == nil)
        let folder = try #require(used.withLock { $0 })
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func theUsersFoldersAreOutOfReach() async throws {
        let touch = URL(filePath: "/usr/bin/touch")
        for folder in [URL(filePath: "/Users/Shared"), FileManager.default.temporaryDirectory] {
            let file = folder.appending(path: "carrel-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            try? await WordConverter.runGuarded(touch, [file.path])
            #expect(FileManager.default.fileExists(atPath: file.path) == (folder.path != "/Users/Shared"))
        }
    }

    @Test func aProgramIsStopped() async throws {
        let sleep = URL(filePath: "/bin/sleep"), start = ContinuousClock.now
        await #expect(throws: (any Error).self) { try await WordConverter.run(sleep, ["20"], limit: 0.2) }
        // One that does not listen.
        await #expect(throws: (any Error).self) {
            try await WordConverter.run(URL(filePath: "/bin/sh"), ["-c", "trap '' TERM; while :; do /bin/sleep 0.1; done"], limit: 0.3)
        }
        let task = Task { try await WordConverter.run(sleep, ["20"]) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        await #expect(throws: (any Error).self) { try await WordConverter.run(URL(filePath: "/no/such"), []) }
        #expect(ContinuousClock.now - start < .seconds(isOnSharedMac ? 18 : 10))
    }
}

@Test(arguments: [
    ("Supplementary Table 1", "Supplementary Table 1"), ("S1 Table. All the towns.", "S1 Table"),
    ("Additional file 2: Figures", "Additional file 2"),
    ("Supplementary\n Information", "Supplementary Information"), ("Appendix B", "Appendix B"), ("Main text figures", nil), ("Data", nil),
    ("", nil),
    ("Supplementary words that go on for much longer than a tab", nil),
])
func anAppendixHasTheNameThePaperGivesIt(_ words: String, _ name: String?) {
    #expect(OpenPapers.name(from: words) == name)
}
