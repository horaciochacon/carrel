import Foundation
import Kit
import Library
import Support
import Testing

@testable import App

private let heat = "10.1000/heat"
private let proxy = "https://proxy.example.edu/login?url="

extension AppTests {
    /// With an empty folder that stands in for Downloads.
    private func libraryRoom() async throws -> (Room, URL, () -> [URL]) {
        let room = try await Room()
        let folder = room.root.appending(path: ".downloads")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        (room.shell.downloads.folder, room.shell.downloads.pause) = (folder, .milliseconds(20))
        final class Seen { var urls: [URL] = [] }
        let seen = Seen()
        room.shell.browse = { seen.urls.append($0) }
        room.work.configuration = Configuration("access.library-proxy = '\(proxy)'", settings: AppSettings.all)
        let paper = Reference(
            type: "article", key: "lee2021heat", fields: ["author": "Lee, Ana", "title": "Heat in cities", "date": "2021", "doi": heat])
        _ = try await room.work.store.add(paper, pdf: nil)
        #expect(await room.eventually { room.paper("lee2021heat") != nil })
        room.work.open("lee2021heat")
        return (room, folder, { seen.urls })
    }

    private func labels(_ room: Room) -> [String] { room.paper("lee2021heat")?.parts.map(\.label) ?? [] }

    @Test func thePaperOpensThroughTheLibraryAndItsPDFComesIn() async throws {
        let (room, folder, seen) = try await libraryRoom()
        let old = try room.pdf { _ in "Heat in cities\nAna Lee\ndoi:10.1000/heat\nAbstract" }
        try FileManager.default.copyItem(at: old, to: folder.appending(path: "old.pdf"))
        let data = try Data(contentsOf: old)
        room.window.run("open-through-library")
        #expect(await room.eventually { seen().map(\.absoluteString) == [proxy + "https://doi.org/10.1000/heat"] })
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.isWorking == true })
        try await Task.sleep(for: .milliseconds(150))
        #expect(labels(room).isEmpty, "what was there before is not for it")

        // Another paper, one half written, and then the right one.
        let other = try room.pdf { _ in "Rain on plains\nBo Abe\ndoi:10.1000/rain\nAbstract" }
        try FileManager.default.copyItem(at: other, to: folder.appending(path: "other.pdf"))
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .use(folder.appending(path: "other.pdf")) })
        let new = folder.appending(path: "new.pdf")
        try data.prefix(40).write(to: new)
        try await Task.sleep(for: .milliseconds(150))
        #expect(labels(room).isEmpty)
        try data.write(to: new)
        #expect(await room.eventually { labels(room) == ["Main text"] && room.shell.fetch.notes.isEmpty })
        #expect(FileManager.default.fileExists(atPath: new.path), "the download stays where it was")
        room.shell.downloads.stop()
    }

    @Test func withoutAnAddressTheUserIsToldWhereToSetIt() async throws {
        let (room, _, seen) = try await libraryRoom()
        room.work.configuration = Configuration()
        room.window.run("open-through-library")
        #expect(seen().isEmpty && room.work.notice?.contains("library-proxy") == true)
    }

    @Test func aQuestionStaysAndIsAskedAgain() async throws {
        let (room, folder, _) = try await libraryRoom()
        let fetch = room.shell.fetch, other = folder.appending(path: "other.pdf")
        room.shell.downloads.patience = .seconds(isOnSharedMac ? 5 : 0.6)
        room.window.run("open-through-library")
        #expect(await room.eventually { fetch.notes["lee2021heat"]?.isWorking == true })
        try FileManager.default.copyItem(at: room.pdf { _ in "Rain on plains\nBo Abe\ndoi:10.1000/rain\nAbstract" }, to: other)
        #expect(await room.eventually { fetch.notes["lee2021heat"]?.next == .use(other) })
        // As when a download from the open archives has ended.
        fetch.tell(nil, about: "lee2021heat")
        #expect(await room.eventually { fetch.notes["lee2021heat"]?.next == .use(other) })
        try await Task.sleep(for: room.shell.downloads.patience + .milliseconds(200))
        #expect(fetch.notes["lee2021heat"]?.next == .use(other), "it outlasts the wait")
    }

    @Test func aSecondPDFOfThePaperIsNotPassedOver() async throws {
        let (room, folder, _) = try await libraryRoom()
        let pdf = try room.pdf { _ in "Heat in cities\nAna Lee\ndoi:10.1000/heat\nAbstract" }, new = folder.appending(path: "new.pdf")
        _ = try await room.work.store.addPDF(pdf, label: "Main text", to: "lee2021heat")
        #expect(await room.eventually { labels(room) == ["Main text"] })
        room.window.run("open-through-library")
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.isWorking == true })
        try FileManager.default.copyItem(at: pdf, to: new)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .use(new) })
        #expect(labels(room) == ["Main text"])
        room.shell.downloads.stop()
    }

    @Test func waitingEnds() async throws {
        let (room, _, _) = try await libraryRoom()
        room.shell.downloads.patience = .milliseconds(100)
        // Between two looks from outside, it could be over already.
        var hasWaited = false
        let watch = Watch { if room.shell.fetch.notes["lee2021heat"]?.isWorking == true { hasWaited = true } }
        defer { withExtendedLifetime(watch) {} }
        room.window.run("open-through-library")
        #expect(await room.eventually { hasWaited && room.shell.fetch.notes.isEmpty })
    }

    @Test(arguments: [
        ("10.1016/S0140-6736(24)00367-2", proxy, "\(proxy)https://doi.org/10.1016/s0140-6736(24)00367-2"),
        ("10.1002/a<1>;2&b#c?d", proxy, "\(proxy)https://doi.org/10.1002/a%3C1%3E%3B2%26b%23c%3Fd"),
        (
            "10.1000/heat", "https://p.example.edu/login?qurl=",
            "https://p.example.edu/login?qurl=https%3A%2F%2Fdoi%2Eorg%2F10%2E1000%2Fheat"
        ),
    ]) func addressesKeepTheWholeDOI(doi: String, proxy: String, address: String) {
        #expect(LibraryAccess.address(of: doi, through: proxy)?.absoluteString == address)
    }

    @Test func onlyASafeAddressIsTaken() {
        for text in ["http://proxy.example.edu/login?url=", "proxy.example.edu", "https://", "javascript:1"] {
            let own = Configuration("access.library-proxy = '\(text)'", settings: AppSettings.all)
            #expect(own[LibraryAccess.proxy].isEmpty && own.problems.count == 1, "\(text)")
        }
    }
}
