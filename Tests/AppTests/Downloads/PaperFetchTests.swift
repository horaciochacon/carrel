import Foundation
import Kit
import Library
import Sources
import Support
import Synchronization
import Testing

@testable import App

private let heat = "10.1000/heat"
private let known = [heat: FakeRegistry.Record(title: "Heat in cities", family: "Lee", year: 2021)]

/// The open archive with one paper.
private final class Archive: Sendable {
    struct State {
        var hasPaper = true, isOffline = false, isWaiting = false, isArchiveDown = false
        /// Where else the published paper is, as OpenAlex tells it.
        var elsewhere = ""
        /// Names and sizes, as the archive tells them.
        var others: [(String, Int)] = []
        /// What the paper says of its files.
        var captions: [String: String] = [:]
        var broken: Set<String> = []
        var cutOff: Set<String> = []
        var brought: [String] = []
        /// Made once, as two made alike still differ in their dates.
        var made: [String: Data] = [:]
    }
    let state = Mutex(State())

    init(_ change: (inout State) -> Void = { _ in }) { state.withLock { change(&$0) } }
    var brought: [String] { state.withLock(\.brought) }
    func set(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    var papers: OpenPapers {
        OpenPapers { [self] request in
            let now = state.withLock { $0 }
            if now.isOffline { throw URLError(.notConnectedToInternet) }
            let url = try #require(request.url), address = url.absoluteString
            if now.isArchiveDown, address.contains("idconv") { throw URLError(.timedOut) }
            var body = "{}"
            if address.contains("openalex"), !now.elsewhere.isEmpty {
                body =
                    #"{"locations":[{"is_oa":true,"landing_page_url":"https://journal.example/x","pdf_url":"\#(now.elsewhere)","version":"publishedVersion"}]}"#
            }
            if address.contains("idconv") { body = #"{"records":[{"pmcid":"PMC1"}]}"# }
            if address.contains("list-type") {
                let files = (now.hasPaper ? [("PMC1.1.pdf", 9)] : []) + [("PMC1.1.xml", 9)] + now.others
                body = "<L>" + files.map { "<Contents><Key>PMC1.1/\($0.0)</Key><Size>\($0.1)</Size></Contents>" }.joined() + "</L>"
            }
            if address.hasSuffix(".xml") {
                body =
                    "<article xmlns:x='x'>"
                    + now.captions.map {
                        "<supplementary-material><media x:href='\($0.key)'/><caption>\($0.value)</caption></supplementary-material>"
                    }.joined() + "</article>"
            }
            return (Data(body.utf8), try HTTPURLResponse.to(url))
        } download: { [self] request in
            let url = try #require(request.url), name = url.lastPathComponent
            while state.withLock(\.isWaiting) { try await Task.sleep(for: .milliseconds(5)) }
            if state.withLock({ $0.cutOff.contains(name) }) { throw URLError(.networkConnectionLost) }
            state.withLock { $0.brought.append(name) }
            let file = FileManager.default.temporaryDirectory.appending(path: "carrel-fetch-\(UUID().uuidString).tmp")
            let isBroken = state.withLock { $0.broken.contains(name) }
            let fresh =
                name.hasSuffix(".docx") ? Data("PK\u{3}\u{4} \(name)".utf8) : try SamplePDF.make(pages: 1) { _ in "This is \(name)" }
            let content = state.withLock { state in
                if state.made[name] == nil { state.made[name] = fresh }
                return state.made[name] ?? fresh
            }
            try (isBroken ? Data("<html>".utf8) : content).write(to: file)
            return (file, try HTTPURLResponse.to(url))
        }
    }
}

extension AppTests {
    private func room(_ archive: Archive) async throws -> Room {
        let room = try await Room(registry: FakeRegistry(known))
        room.shell.fetch.source = archive.papers
        return room
    }

    private func add(in room: Room) async throws {
        room.press("n", .command)
        let _: AddPaper = try await room.formOnShow()
        room.paste(heat)
        #expect(await room.eventually { (room.shell.form as? AddPaper)?.details.title == "Heat in cities" })
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "lee2021heat" })
    }

    private func labels(_ room: Room) -> [String] { room.paper("lee2021heat")?.parts.map(\.label) ?? [] }
    private func isDone(_ room: Room) -> Bool { room.shell.fetch.notes["lee2021heat"]?.isWorking != true }

    @Test func aPaperAddedByItsDOIGetsItsPDFAndAppendices() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5), ("two.pdf", 6)] }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { labels(room) == ["Main text", "Appendix", "Appendix 2"] && room.shell.fetch.notes.isEmpty })
        #expect(room.work.current?.part == "main", "the paper is on show and not the appendix")
        #expect(archive.brought == ["PMC1.1.pdf", "one.pdf", "two.pdf"])
    }

    @Test func aDroppedPaperGetsOnlyItsAppendix() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5)] }
        let room = try await room(archive)
        let file = try room.pdf { _ in "Heat in cities\nAna Lee\ndoi:10.1000/heat\nAbstract" }
        room.drop([file])
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        room.press("\r")
        #expect(await room.eventually { labels(room) == ["Main text", "Appendix"] })
        #expect(archive.brought == ["one.pdf"])
    }

    @Test func whatDoesNotComeIsSaidAndCanBeTriedAgain() async throws {
        let archive = Archive { $0.isOffline = true }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .again })
        archive.set { ($0.isOffline, $0.others, $0.broken) = (false, [("one.pdf", 5), ("notes.docx", 5)], ["PMC1.1.pdf"]) }
        room.window.run("find-pdf")
        #expect(await room.eventually { labels(room) == ["Appendix"] && isDone(room) })
        let note = try #require(room.shell.fetch.notes["lee2021heat"])
        #expect(note.text.contains("no site gave the PDF") && note.text.contains("notes.docx"))
        let page = try #require(URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/PMC1/"))
        #expect(note.next == .browse(page))
        // The paper goes before the appendix that came first.
        archive.set { $0.broken = [] }
        room.window.run("find-pdf")
        #expect(await room.eventually { labels(room) == ["Main text", "Appendix"] })
    }

    @Test func theLargestWaitUntilTheUserAsks() async throws {
        let archive = Archive { $0.others = [("one.pdf", 150_000_000), ("two.pdf", 140_000_000), ("small.pdf", 5)] }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .rest })
        #expect(archive.brought == ["PMC1.1.pdf", "one.pdf", "small.pdf"])
        #expect(room.shell.fetch.notes["lee2021heat"]?.text == "1 appendix left, 140 MB.")
        room.shell.fetch.notes["lee2021heat"]?.next?.run("lee2021heat", in: room.work)
        #expect(await room.eventually { archive.brought.contains("two.pdf") && isDone(room) })
        #expect(labels(room).filter { $0.hasPrefix("Appendix") }.count == 3, "the same file does not come twice")
    }

    private static let converter = WordConverter { word, folder in
        let name = try String(contentsOf: word, encoding: .utf8)
        try SamplePDF.make(pages: 1) { _ in "Made of \(name)" }.write(to: folder.appending(path: "document.pdf"))
    }

    @Test func aWordFileBecomesAnAppendixAndIsKept() async throws {
        let archive = Archive {
            $0.others = [("one.docx", 5), ("two.docx", 6), ("three.pdf", 7), ("data.xlsx", 8)]
            $0.captions = ["one.docx": "Supplementary Table 1", "two.docx": "Supplementary Table 1"]
        }
        let room = try await room(archive)
        room.shell.fetch.converter = { Self.converter }
        try await add(in: room)
        #expect(await room.eventually { labels(room).count == 4 && isDone(room) })
        #expect(Set(labels(room)) == ["Main text", "Supplementary Table 1", "Supplementary Table 1 (2)", "Appendix"])
        let folder = room.root.appending(path: "lee2021heat"), files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        for name in ["supplementary-table-1", "supplementary-table-1-2"] {
            #expect(files.contains("\(name).pdf") && files.contains("\(name).docx"), "\(files)")
        }
        #expect(room.shell.fetch.notes["lee2021heat"]?.text == "Not PDFs, so only online: data.xlsx.")
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appending(path: "main.pdf").path)[.posixPermissions] as? Int
        #expect(mode == 0o644)

        // Now the archive tells the sizes that the files really had. Nothing comes twice, also when the
        // user has changed one and there is nothing left to read them with.
        func size(_ name: String) throws -> Int {
            try #require(try folder.appending(path: name).resourceValues(forKeys: [.fileSizeKey]).fileSize)
        }
        let sizes = try [
            "one.docx": size("supplementary-table-1.docx"), "two.docx": size("supplementary-table-1-2.docx"),
            "three.pdf": size("appendix.pdf"),
        ]
        archive.set { ($0.others, $0.brought) = (sizes.map { ($0.key, $0.value) }, []) }
        try Data("PK and more words".utf8).write(to: folder.appending(path: "supplementary-table-1.docx"))
        try FileManager.default.removeItem(at: folder.appending(path: "supplementary-table-1-2.docx"))
        room.shell.fetch.converter = { nil }
        room.window.run("find-pdf")
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text == "Nothing new was found." })
        #expect(archive.brought.isEmpty)
    }

    @Test func aWordFileThatCannotBeShownIsNamed() async throws {
        let archive = Archive { $0.others = [("one.docx", 5)] }
        let room = try await room(archive)
        room.shell.fetch.converter = { nil }
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text == "LibreOffice is needed to show one.docx." })
        #expect(!archive.brought.contains("one.docx"))
        struct Failure: Error {}
        room.shell.fetch.converter = { WordConverter { _, _ in throw Failure() } }
        room.window.run("find-pdf")
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text == "No PDF could be made of one.docx." })
        #expect(labels(room) == ["Main text"])
    }

    @Test func nothingComesByItselfIfTheUserSaysSo() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5)] }
        let room = try await room(archive)
        room.work.configuration = Configuration("downloads.automatic = false", settings: AppSettings.all)
        try await add(in: room)
        try await Task.sleep(for: .milliseconds(400))
        #expect(room.shell.fetch.notes.isEmpty && archive.brought.isEmpty)
        // What was said about the paper goes when it may not be so any more.
        archive.set { $0.isOffline = true }
        room.window.run("find-pdf")
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .again })
        room.shell.fetch.begin("lee2021heat", in: room.work)
        #expect(room.shell.fetch.notes.isEmpty)
        archive.set { $0.isOffline = false }
        // Asking for it still works.
        room.window.run("find-pdf")
        #expect(await room.eventually { labels(room) == ["Main text", "Appendix"] })
    }

    /// A paper from before, with its PDF and nothing said of what the archives have.
    private func older(in room: Room) async throws {
        room.shell.fetch.patience = .milliseconds(20)
        let paper = Reference(
            type: "article", key: "lee2021heat", fields: ["author": "Lee, Ana", "title": "Heat in cities", "date": "2021", "doi": heat])
        _ = try await room.work.store.add(paper, pdf: room.pdf { _ in "Heat in cities" })
        #expect(await room.eventually { room.paper("lee2021heat") != nil })
    }

    @Test func anOlderPaperIsLookedForOnceWhenItIsOpened() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5)] }
        let room = try await room(archive)
        try await older(in: room)
        try await Task.sleep(for: .milliseconds(150))
        #expect(archive.brought.isEmpty, "it was not opened yet")
        room.work.open("lee2021heat")
        #expect(await room.eventually { labels(room) == ["Main text", "Appendix"] && room.paper("lee2021heat")?.searched == heat })
        #expect(room.shell.fetch.notes.isEmpty && room.work.current?.part == "main")
        // What the user removes stays away, also after the app was opened again.
        _ = try await room.work.store.removePDF("appendix", from: "lee2021heat")
        #expect(await room.eventually { labels(room) == ["Main text"] })
        let next = PaperFetch()
        (next.source, next.patience) = (archive.papers, .zero)
        next.check(in: room.work)
        try await Task.sleep(for: .milliseconds(150))
        #expect(archive.brought == ["one.pdf"] && labels(room) == ["Main text"])
    }

    @Test func nothingIsSaidWhenAnOlderPaperHasNoMore() async throws {
        let archive = Archive { $0.isOffline = true }
        let room = try await room(archive)
        try await older(in: room)
        room.work.open("lee2021heat")
        try await Task.sleep(for: .milliseconds(200))
        #expect(room.shell.fetch.notes.isEmpty && room.paper("lee2021heat")?.searched == nil, "it is looked for another day")
        archive.set { $0.isOffline = false }
        let next = PaperFetch()
        (next.source, next.patience) = (archive.papers, .zero)
        next.check(in: room.work)
        #expect(await room.eventually { room.paper("lee2021heat")?.searched == heat })
        #expect(next.notes.isEmpty && archive.brought.isEmpty)
    }

    @Test func anOlderPaperStaysAsItIsIfTheUserSaysSo() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5)] }
        let room = try await room(archive)
        room.work.configuration = Configuration("downloads.automatic = false", settings: AppSettings.all)
        try await older(in: room)
        room.work.open("lee2021heat")
        try await Task.sleep(for: .milliseconds(200))
        #expect(archive.brought.isEmpty && room.paper("lee2021heat")?.searched == nil)
    }

    @Test func appendicesCanWait() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5)] }
        let room = try await room(archive)
        room.work.configuration = Configuration("downloads.appendices-mb = 0", settings: AppSettings.all)
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .rest })
        #expect(archive.brought == ["PMC1.1.pdf"])
    }

    @Test func aPDFThatTheUserAddsMeanwhileIsTheOneThatStays() async throws {
        let archive = Archive { $0.isWaiting = true }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text == "Downloading the PDF…" })
        let own = try room.pdf { _ in "Mine" }
        _ = try await room.work.store.addPDF(own, label: "Main text", to: "lee2021heat")
        #expect(await room.eventually { labels(room).count == 1 })
        archive.set { $0.isWaiting = false }
        #expect(await room.eventually { isDone(room) })
        #expect(labels(room) == ["Main text"])
        #expect(FileManager.default.contentsEqual(atPath: own.path, andPath: room.root.appending(path: "lee2021heat/main.pdf").path))
    }

    @Test func nothingComesOnceTheLibraryIsLeft() async throws {
        let archive = Archive { $0.isWaiting = true }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text == "Downloading the PDF…" })
        room.window.letGo()
        #expect(await room.eventually { room.shell.fetch.notes.isEmpty })
        #expect(labels(room).isEmpty && archive.brought.isEmpty)
    }

    /// Waits in the middle of the download of the paper.
    private func waiting(_ archive: Archive) async throws -> Room {
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text == "Downloading the PDF…" })
        return room
    }

    @Test func aRenamedPaperStillGetsItsPDF() async throws {
        let archive = Archive { ($0.isWaiting, $0.others) = (true, [("one.pdf", 5)]) }
        let room = try await waiting(archive)
        let form: RenameKey = try await room.form("rename-key")
        form.write("lee2021hot")
        #expect(await room.eventually { form.canSubmit })
        form.submit()
        #expect(await room.eventually { room.paper("lee2021hot") != nil && room.shell.fetch.notes["lee2021hot"]?.isWorking == true })
        archive.set { $0.isWaiting = false }
        #expect(await room.eventually { room.paper("lee2021hot")?.parts.count == 2 && room.shell.fetch.notes.isEmpty })
    }

    @Test func aDownloadNeverGoesToAnotherPaperOfTheSameName() async throws {
        let archive = Archive { $0.isWaiting = true }
        let room = try await waiting(archive)
        let entry = room.root.appending(path: "lee2021heat/entry.bib")
        let text = try String(contentsOf: entry, encoding: .utf8)
        try text.replacing(heat, with: "10.1000/other").write(to: entry, atomically: true, encoding: .utf8)
        #expect(await room.eventually { room.paper("lee2021heat")?.reference.doi == "10.1000/other" })
        archive.set { $0.isWaiting = false }
        #expect(await room.eventually { room.shell.fetch.notes.isEmpty })
        #expect(labels(room).isEmpty)
    }

    @Test func aRemovedPaperStopsItsDownloads() async throws {
        let archive = Archive { ($0.isWaiting, $0.others) = (true, [("one.pdf", 5)]) }
        let room = try await waiting(archive)
        try await room.work.store.remove("lee2021heat")
        #expect(await room.eventually { room.paper("lee2021heat") == nil })
        archive.set { $0.isWaiting = false }
        #expect(await room.eventually { room.shell.fetch.notes.isEmpty })
        #expect(archive.brought == ["PMC1.1.pdf"] && !room.folders.contains("lee2021heat"))
    }

    @Test func aLostConnectionIsNotCalledARefusal() async throws {
        let archive = Archive { $0.cutOff = ["PMC1.1.pdf"] }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { isDone(room) && room.shell.fetch.notes["lee2021heat"] != nil })
        let note = try #require(room.shell.fetch.notes["lee2021heat"])
        #expect(note.next == .again && note.text.contains("connection failed"))
    }

    @Test func askingWhenAllIsThereSaysSo() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5)] }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { labels(room).count == 2 && room.shell.fetch.notes.isEmpty })
        // Now the archive tells the size that the file really has.
        let size = try #require(try room.root.appending(path: "lee2021heat/appendix.pdf").resourceValues(forKeys: [.fileSizeKey]).fileSize)
        archive.set { ($0.others, $0.brought) = ([("one.pdf", size)], []) }
        room.window.run("find-pdf")
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text == "Nothing new was found." })
        #expect(archive.brought.isEmpty)
    }

    @Test func aSilentArchiveIsNotCalledEmpty() async throws {
        let archive = Archive { $0.others = [("one.pdf", 5)] }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { labels(room).count == 2 && room.shell.fetch.notes.isEmpty })
        archive.set { $0.isArchiveDown = true }
        room.window.run("find-pdf")
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .again })
        #expect(room.shell.fetch.notes["lee2021heat"]?.text == "The archive with the appendices gave no answer.")
    }

    @Test func aRefusalIsNotCalledClosed() async throws {
        let archive = Archive { $0.hasPaper = false }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { isDone(room) && room.shell.fetch.notes["lee2021heat"] != nil })
        _ = try await room.work.store.addPDF(try room.pdf { _ in "Draft" }, label: "Accepted manuscript", to: "lee2021heat")
        #expect(await room.eventually { labels(room).count == 1 })
        room.window.run("find-pdf")
        #expect(
            await room.eventually {
                room.shell.fetch.notes["lee2021heat"]?.text.hasPrefix("The published PDF is not openly available.") == true
            })
        archive.set { ($0.elsewhere, $0.broken) = ("https://journal.example/x.pdf", ["x.pdf"]) }
        room.window.run("find-pdf")
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.text.hasPrefix("No site gave the published PDF.") == true })
        if case .browse = room.shell.fetch.notes["lee2021heat"]?.next {} else { Issue.record("the user cannot open the page") }
    }

    @Test func whatIsLeftToGetIsStillOfferedAfterARename() async throws {
        let archive = Archive { $0.others = [("one.pdf", 250_000_000)] }
        let room = try await room(archive)
        try await add(in: room)
        #expect(await room.eventually { room.shell.fetch.notes["lee2021heat"]?.next == .rest })
        let form: RenameKey = try await room.form("rename-key")
        form.write("lee2021hot")
        #expect(await room.eventually { form.canSubmit })
        form.submit()
        #expect(await room.eventually { room.shell.fetch.notes["lee2021hot"]?.next == .rest && room.shell.fetch.notes.count == 1 })
    }

    @Test func aPaperAddedUnderAKeyThatIsBusyGetsItsOwnSearch() async throws {
        let archive = Archive { $0.isWaiting = true }
        let room = try await waiting(archive)
        room.shell.fetch.begin("lee2021heat", isNew: true, in: room.work)
        await Task.yield()
        archive.set { $0.isWaiting = false }
        #expect(await room.eventually { labels(room) == ["Main text"] && isDone(room) })
        #expect(room.shell.fetch.notes["lee2021heat"]?.text == "The open archive has no appendix for it.")
    }

    @Test func theNamesTellWhatIsStillMissing() {
        func paper(_ labels: String...) -> Paper {
            var paper = SampleLibrary.paper(1, highlights: 0)
            paper.parts = labels.map { PDFPart(id: $0, file: $0, label: $0) }
            return paper
        }
        #expect(!paper("Appendix", "S1 File", "Supplementary methods").hasMainText)
        #expect(paper("Preprint").hasMainText && !paper("Preprint").hasPublishedText)
        #expect(paper("Main text").hasPublishedText && paper("Paper", "Appendix").hasPublishedText)
        #expect(paper("Appendix", "Appendix 2").freeLabel("Appendix") == "Appendix 3")
    }
}
