import AppKit
import Kit
import Library
import Sources
import Support
import SwiftUI
import Testing

@testable import App

extension AppTests {
    /// A room beside a made-up Zotero with three papers, the first with a PDF and highlights.
    @MainActor final class ZoteroRoom {
        static let sentence = "Heat drives people from their towns"
        let zotero: SampleZotero, room: Room
        private let place: TemporaryFolder
        private var folder: URL { place.url }
        let black: Int, file: Int

        static func page(_ number: Int) -> String { number == 1 ? "Before it. \(sentence). And after it." : "Page \(number) says little." }

        init(settings: String = "") async throws {
            place = try TemporaryFolder()
            zotero = try SampleZotero(in: place.url)
            try zotero.collect(1, "Dissertation")
            try zotero.collect(2, "Aim 2", in: 1)
            black = try zotero.add(
                ["title": "The effect of change", "date": "2011-00-00 2011", "DOI": "10.1000/black"], authors: ["Black, Richard"],
                collections: [2])
            let pdf = try SamplePDF.make(pages: 3, text: Self.page)
            file = try zotero.attach(
                pdf, named: "black.pdf", to: black,
                marks: [
                    // Any rectangle that the words are under.
                    .init("HOT", Self.sentence, comment: "For the introduction", colour: "#ff6666", page: 1, rects: [[0, 0, 612, 792]]),
                    .init("INK", kind: 4, page: 1),
                ])
            try zotero.attach(try SamplePDF.make { _ in "More" }, named: "mmc1.pdf", title: "Supplement", to: black)
            try zotero.attach(pdf, named: "again.pdf", to: black)
            try zotero.add(["title": "Human migration", "date": "2019-00-00 2019"], authors: ["Cattaneo, Cristina"])
            try zotero.add(["title": "Climate and migration", "date": "2021-00-00 2021"], authors: ["Hoffmann, Roman"], collections: [1])
            room = try await Room(settings: "[zotero]\nfolder = \"\(place.url.path)\"\n" + settings)
        }

        func picker() async throws -> ZoteroPicker {
            let form: ZoteroPicker = try await room.form("add-from-zotero")
            #expect(await room.eventually { form.library != nil || form.problem != nil })
            return form
        }
        /// A file in Zotero's folder.
        func pdf(_ name: String) throws -> URL? {
            let storage = folder.appending(path: "storage")
            return try FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil).map {
                $0.appending(path: name)
            }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        }
        func isDone() async -> Bool { await room.eventually { self.room.shell.form == nil } }
        func paper(_ key: String) async -> Paper? { await room.work.store.paper(key) }
    }

    @Test func aPaperComesFromZoteroWithItsHighlights() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let form = try await place.picker()
        #expect(form.papers.count == 3 && form.chosen.isEmpty && !form.canSubmit)
        room.press("black 2011")
        #expect(form.papers.map(\.authors) == ["Black"] && form.mainTitle == "Add Paper")
        room.press("\r")
        #expect(await place.isDone())
        let paper = try #require(await place.paper("black2011effect"))
        #expect(paper.reference.doi == "10.1000/black" && paper.parts.map(\.label) == ["Main text", "Appendix"])
        let mark = try #require(paper.highlights.first)
        #expect(paper.highlights.count == 1 && mark.zotero == "HOT" && mark.page == 1 && mark.colour == 6 && mark.part == "main")
        // In the text, and no larger than it.
        #expect(mark.start == 11 && mark.length == ZoteroRoom.sentence.count && mark.rects.count == 1 && (mark.rects.first?.h ?? 100) < 40)
        #expect(paper.thoughts == [mark.id: "For the introduction"] && paper.source == "zotero:ITEM1")
        #expect(room.work.shown?.paper == paper.id)
        #expect(room.shell.news == "Added 1 paper and 1 highlight from Zotero. 1 drawing stayed there, as Carrel shows none.")
    }

    @Test func addingAgainBringsOnlyWhatIsNew() async throws {
        let place = try await ZoteroRoom(), room = place.room
        _ = try await place.picker()
        room.press("black\r")
        #expect(await place.isDone())
        let was = try #require(await place.paper("black2011effect")), first = try #require(was.highlights.first)
        _ = try await room.work.store.setThought("My own words", for: first.id, in: was.id, was: "For the introduction")
        try place.zotero.mark([.init("NEW", "Before it", page: 1, rects: [[0, 0, 612, 792]])], in: place.file)

        let form = try await place.picker()
        #expect(form.known.values.map(\.self) == [was.id])
        room.press("black")
        #expect(form.mainTitle == "Add What Is New")
        room.press("\r")
        #expect(await place.isDone())
        let now = try #require(await place.paper(was.id))
        #expect(
            now.highlights.compactMap(\.zotero).sorted() == ["HOT", "NEW"] && now.thoughts == [first.id: "My own words"]
                && now.parts == was.parts)
        _ = try await place.picker()
        room.press("black\r")
        #expect(await place.isDone())
        #expect(await place.paper(was.id) == now && room.shell.news == "Nothing in Zotero was new.")
    }

    @Test func severalAreTickedWithTheKeys() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let tabs = room.work.tabs.count
        let form = try await place.picker()
        room.press(Room.tab)
        #expect(form.focus == "list")
        // The newest first: Hoffmann, Cattaneo, Black.
        room.press("j j ")
        #expect(form.ticked.count == 2 && form.mainTitle == "Add 2 Papers" && form.unfinished == "2 papers ticked")
        // Ticks stay while the user looks for others.
        room.press("/black")
        #expect(form.chosen.map(\.authors) == ["Hoffmann", "Cattaneo"])
        room.press("\r")
        #expect(await place.isDone())
        #expect(room.folders.isSuperset(of: ["hoffmann2021climate", "cattaneo2019human"]) && !room.folders.contains("black2011effect"))
        #expect(room.work.tabs.count == tabs && room.shell.news == "Added 2 papers from Zotero.")
    }

    @Test func theHighlightsCanStayInZotero() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let form = try await place.picker()
        room.press("black" + Room.tab + Room.tab + Room.tab)
        #expect(form.focus == "highlights")
        room.press(" ")
        #expect(!form.bringsHighlights)
        room.press("\r")
        #expect(await place.isDone())
        #expect(await place.paper("black2011effect")?.highlights == [] && room.shell.news == "Added 1 paper from Zotero.")
    }

    /// The PDF that Carrel has may be from another site, with other pages.
    @Test func highlightsMoveToAnotherCopyOfThePaper() async throws {
        let place = try await ZoteroRoom(), room = place.room
        try place.zotero.mark([.init("GONE", "Page 0 says little.", comment: "Kept", rects: [[0, 0, 612, 792]])], in: place.file)
        let own = try room.pdf("own.pdf", pages: 3) { $0 == 0 ? "A cover" : ZoteroRoom.page($0) + " " }
        let reference = Reference(type: "article", key: "mine", fields: ["title": "{Effect}", "doi": "10.1000/BLACK"])
        _ = try await room.work.store.add(reference, pdf: own)
        #expect(await room.eventually { room.paper("mine") != nil })
        _ = try await place.picker()
        room.press("black\r")
        #expect(await place.isDone())
        let paper = try #require(await place.paper("mine"))
        #expect(paper.parts.map(\.label) == ["Main text", "Appendix"] && paper.highlights.count == 2)
        #expect(paper.highlights.first { $0.zotero == "HOT" }?.notFound == nil)
        let gone = try #require(paper.highlights.first { $0.zotero == "GONE" })
        #expect(gone.notFound == true && paper.thoughts[gone.id] == "Kept")
    }

    @Test func theListIsNarrowedToACollection() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let form = try await place.picker()
        room.press(Room.tab + "c")
        #expect(form.isChoosing && form.focus == "find" && form.places.map { $0?.name } == [nil, "Dissertation", "Aim 2"])
        room.press("aim\r")
        #expect(!form.isChoosing && form.collection?.name == "Aim 2" && form.papers.map(\.authors) == ["Black"] && form.focus == "list")
        // Escape leaves the collections, and then the form.
        room.press("c" + Room.escape)
        #expect(!form.isChoosing && room.shell.form === form && form.collection?.name == "Aim 2")
        room.press(Room.escape)
        #expect(room.shell.form == nil)
    }

    @Test func saysWhenThereIsNoZotero() async throws {
        let room = try await Room(settings: "[zotero]\nfolder = \"/nowhere/Zotero\"\n")
        let form: ZoteroPicker = try await room.form("add-from-zotero")
        #expect(await room.eventually { form.problem?.contains("“/nowhere/Zotero”") == true })
        #expect(form.status == nil && !form.canSubmit)
    }

    /// What the user marked in both is there once, with what they wrote in Carrel.
    @Test func aPassageHighlightedInBothStaysOne() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let own = try room.pdf("own.pdf", pages: 3, ZoteroRoom.page)
        try FileManager.default.removeItem(at: own)
        try FileManager.default.copyItem(at: try #require(try place.pdf("black.pdf")), to: own)
        _ = try await room.work.store.add(
            Reference(type: "article", key: "mine", fields: ["title": "Effect", "doi": "10.1000/black"]), pdf: own)
        let mark = Highlight(
            id: "own", part: "main", page: 1, rects: [Rect(x: 1, y: 2, w: 3, h: 4)], start: 11, length: ZoteroRoom.sentence.count,
            colour: 2,
            text: ZoteroRoom.sentence, created: Date(timeIntervalSince1970: 0))
        try await room.work.store.setHighlights([mark], was: [], in: "mine")
        #expect(await room.eventually { room.paper("mine")?.highlights.count == 1 })
        for _ in 0..<2 {
            _ = try await place.picker()
            room.press("black\r")
            #expect(await place.isDone())
            let paper = try #require(await place.paper("mine"))
            #expect(paper.highlights.map(\.id) == ["own"] && paper.highlights[0].zotero == "HOT" && paper.highlights[0].colour == 2)
            #expect(paper.thoughts == ["own": "For the introduction"])
        }
    }

    /// The highlight goes back too, or its comment would never come.
    @Test func whatFailsHalfwayIsSaidAndComesTheNextTime() async throws {
        let place = try await ZoteroRoom(), room = place.room
        _ = try await room.work.store.add(
            Reference(type: "article", key: "mine", fields: ["title": "Effect", "doi": "10.1000/black"]), pdf: nil)
        #expect(await room.eventually { room.paper("mine") != nil })
        // The note cannot be replaced.
        let note = room.root.appending(path: "mine/mine.md")
        if !FileManager.default.fileExists(atPath: note.path) { try Data("Mine\n".utf8).write(to: note) }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: note.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: note.path) }
        let form = try await place.picker()
        room.press("black\r")
        #expect(await room.eventually { form.problem != nil })
        #expect(form.problem?.hasPrefix("Not all of “The effect of change” came.") == true && form.ticked.count == 1 && !form.isWorking)
        #expect(await place.paper("mine")?.highlights == [] && room.shell.news?.hasPrefix("Added 1 PDF from Zotero.") == true)

        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: note.path)
        room.press("\r")
        #expect(await place.isDone())
        let paper = try #require(await place.paper("mine"))
        #expect(
            paper.highlights.count == 1 && Array(paper.thoughts.values) == ["For the introduction"]
                && paper.parts.map(\.label) == ["Main text", "Appendix"])
    }

    /// Two papers may share a title, and one may have lost its DOI.
    @Test func aPaperIsKnownByMoreThanItsTitle() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let again = try place.zotero.add(["title": "Human Migration.", "date": "2019-00-00 2019"], authors: ["Other, Ann"])
        let undated = try place.zotero.add(["title": "Editorial"], authors: ["Ash, Jo"])
        let store = room.work.store
        for (key, fields, source) in [
            ("one", ["title": "{Human migration}", "author": "Cattaneo, Cristina", "date": "2019", "doi": "10.1000/own"], "typed"),
            ("two", ["title": "Editorial", "author": "Ash, Jo"], "typed"),
            ("three", ["title": "Renamed since"], "zotero:ITEM\(place.black)"),
        ] { _ = try await store.add(Reference(type: "article", key: key, fields: fields), pdf: nil, source: source) }
        #expect(await room.eventually { room.paper("three") != nil })
        let form = try await place.picker()
        #expect(Set(form.known.values) == ["one", "three"] && form.known[place.black] == "three")
        #expect(form.known[again] == nil && form.known[undated] == nil)
    }

    @Test func whatHasNoPDFHereIsCounted() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let id = try place.zotero.add(["title": "Far away", "date": "2020-00-00 2020"], authors: ["Fir, Lee"])
        try place.zotero.attach(nil, named: "gone.pdf", to: id, marks: [.init("A"), .init("B")])
        _ = try await place.picker()
        room.press("fir\r")
        #expect(await place.isDone())
        #expect(room.shell.news == "Added 1 paper from Zotero. 2 highlights stayed there, as no PDF for them is on this Mac.")
    }

    /// As when the user quits: the one under way is finished, and the others are asked about.
    @Test func leavingEndsAfterTheOneUnderWay() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let form = try await place.picker()
        room.press(Room.tab)
        room.press(" jj ")
        #expect(form.ticked.count == 2)
        // Asked for as soon as the first one is begun. Between two looks from outside it could already be over.
        var leaving: Task<Bool, Never>?
        let watch = Watch {
            if leaving == nil, form.status == "Adding 1 of 2…" { leaving = Task { await room.shell.formIsDone() === form } }
        }
        defer { withExtendedLifetime(watch) {} }
        room.press("\r")
        #expect(await room.eventually { leaving != nil })
        #expect(await leaving?.value == true)
        #expect(form.ticked.count == 1 && room.shell.unfinished(after: form)?.contains("one paper ticked") == true)
        // It goes on from there.
        room.press("\r")
        #expect(await place.isDone())
        #expect(room.folders.isSuperset(of: ["hoffmann2021climate", "black2011effect"]))
    }

    @Test func cancelEndsAfterTheOneUnderWay() async throws {
        let place = try await ZoteroRoom(), room = place.room
        let form = try await place.picker()
        room.press(Room.tab)
        room.press(" jj ")
        // As soon as the first one is begun.
        let watch = Watch { if form.status == "Adding 1 of 2…" { room.press(Room.escape) } }
        defer { withExtendedLifetime(watch) {} }
        room.press("\r")
        #expect(await place.isDone())
        #expect(room.folders.contains("hoffmann2021climate") && !room.folders.contains("black2011effect"))
    }

    @Test func thePickerFitsInTheSmallestWindow() async throws {
        let place = try await ZoteroRoom(), form = try await place.picker()
        let card = NSHostingController(rootView: form.content.frame(width: form.width - 2 * FormCard.margin))
        let height = card.sizeThatFits(in: CGSize(width: form.width, height: 0)).height
        // With the title, five lines of a problem and the buttons around it.
        #expect(14 + 2 * FormCard.margin + 40 + height + 105 + 50 + 14 < place.room.window.window.minSize.height, "\(height)")
    }
}
