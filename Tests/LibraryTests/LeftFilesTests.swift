import Foundation
import Testing

@testable import Library

/// Only what the app itself left, only when it is old, and only inside the library.
@Test func whatWasLeftHalfWrittenGoesToTheTrash() async throws {
    let desk = try Desk()
    let known = try await onePaper(desk).fileCounts
    let one = ".carrel-\(UUID().uuidString).tmp", two = ".carrel-\(UUID().uuidString).tmp"
    try desk.write("Last words", to: "xu2020future/\(one)")
    try FileManager.default.createDirectory(at: desk.file(two), withIntermediateDirectories: true)
    let others = [".carrel-notes.tmp", "xu2020future/.carrel-mine.tmp", "xu2020future/\(one).md", "xu2020future/a.tmp"]
    for other in others { try desk.write("Mine", to: other) }
    let bin = desk.bin
    func cleanUp(after hours: Double) {
        LibraryStore.cleanUp(
            desk.root, known: known, trash: { try FileManager.default.moveItem(at: $0, to: bin.appending(path: $0.lastPathComponent)) },
            now: Date(timeIntervalSinceNow: hours * 3600))
    }
    cleanUp(after: 0.5)
    #expect(desk.exists("xu2020future/\(one)") && desk.exists(two), "another Carrel may still be writing it")
    cleanUp(after: 2)
    #expect(!desk.exists("xu2020future/\(one)") && !desk.exists(two) && others.allSatisfy(desk.exists))
    #expect(try Set(FileManager.default.contentsOfDirectory(atPath: bin.path)) == [one, two])
    #expect(try String(contentsOf: bin.appending(path: one), encoding: .utf8) == "Last words")
}

/// The app looks for them while the user reads, and opening the folders of 2,000 papers took most of a second.
@Test func onlyAFolderWithMoreThanThePapersFilesIsOpened() async throws {
    let desk = try Desk()
    let store = try await onePaper(desk)
    let known = await store.fileCounts
    func find(_ known: [String: Int]) -> (found: [String], opened: [String]) {
        var opened: [String] = []
        let found = LeftFiles.find(in: desk.root, known: known, now: Date(timeIntervalSinceNow: 7200)) { folder in
            // A file, which the store writes at some moment.
            if folder.lastPathComponent != "library.bib" { opened.append(folder.lastPathComponent) }
            return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        }
        return (found.map(\.lastPathComponent), opened)
    }
    let root = desk.root.lastPathComponent
    #expect(find(known).opened == [root])
    let left = ".carrel-\(UUID().uuidString).tmp"
    try desk.write("Last words", to: "xu2020future/\(left)")
    #expect(find(known) == ([left], [root, "xu2020future"]))
    // As on a disk that counts otherwise, and for a folder the store does not know.
    #expect(find(["xu2020future": 40]) == ([left], [root, "xu2020future"]))
    #expect(find([:]) == ([left], [root, "xu2020future"]))
}
