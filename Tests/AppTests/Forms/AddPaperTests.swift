import AppKit
import Kit
import Library
import SwiftUI
import Support
import Testing

@testable import App
@testable import PaperPanel

private let heat = "10.1000/heat"
private let known = [heat: FakeRegistry.Record(title: "Heat in cities", family: "Lee", year: 2021)]
private let rain = "10.1000/rain"
private let rainRecord = FakeRegistry.Record(title: "Rain on roofs", family: "Kim", year: 2019)
private let offlineWords = "No internet connection. Try again, or add the details by hand."

extension AppTests {
    @Test func aPastedDOIFillsTheFormAndReturnAddsThePaper() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        room.press("n", .command)
        let form: AddPaper = try await room.formOnShow()
        #expect(form.focus == "doi" && form.stops.first?.id == "doi")
        room.paste("https://doi.org/10.1000/HEAT")
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        #expect(form.details.authors == "Lee, Ana" && form.details.year == "2021" && form.key == "lee2021heat")
        #expect(form.mainTitle == "Add Paper" && form.problem == nil)
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "lee2021heat" })
        #expect(room.shell.form == nil && room.work.focus == .reader)
        let paper = try #require(room.paper("lee2021heat"))
        #expect(paper.reference.fields["journaltitle"] == "Cities" && paper.reference.fields["date"] == "2021-05")
        let manifest = try String(contentsOf: room.root.appending(path: "lee2021heat/paper.json"), encoding: .utf8)
        #expect(manifest.contains(#""doi""#), "where it came from is kept")
        #expect(room.registry.asked == [heat])
    }

    @Test func aTypedDOIIsLookedUpOnlyWhenItIsWhole() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        // In one go, before the field can be there.
        room.press("n", .command)
        room.press(heat)
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.doi == heat })
        try await room.settle()
        #expect(room.registry.asked.isEmpty && form.mainTitle == "Look Up")
        room.press(Room.tab)
        #expect(form.focus == "title")
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        // Leaving it again asks nothing new.
        room.press(Room.backTab + Room.tab)
        try await room.settle()
        #expect(room.registry.asked == [heat] && form.mainTitle == "Add Paper")
    }

    @Test func noDOIAsksInsteadOfGuessing() async throws {
        let room = try await Room()
        let file = try room.pdf { _ in "Heat in cities\nWords\nReferences\n1. Lee A. Rain. J Clim 2019. doi:10.1000/other.1" }
        #expect(room.drop([file]))
        let form: AddPaper = try await room.formOnShow()
        #expect(form.kind == .paper && !form.offersKinds && form.pdf == file)
        #expect(await room.eventually { form.problem != nil })
        #expect(form.problem?.contains("No DOI was found") == true)
        #expect(form.doi.isEmpty && form.details == .init())
        // Return does not make a paper of nothing.
        room.press("\r")
        #expect(form.problem == "Give the paper a title." && form.focus == "title")
        room.press("Heat in cities\tLee, Ana; Kim, Bo\t21\r")
        #expect(form.problem?.contains("four digits") == true && form.focus == "year")
        room.press("2021")
        #expect(form.key == "lee2021heat")
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "lee2021heat" })
        let paper = try #require(room.paper("lee2021heat"))
        #expect(paper.reference.authors == ["Lee", "Kim"] && paper.reference.doi == nil && paper.parts.map(\.label) == ["Main text"])
        #expect(room.work.current?.part == "main")
    }

    @Test func offlineKeepsWhatWasTyped() async throws {
        let registry = FakeRegistry(known)
        registry.isOffline = true
        let room = try await Room(registry: registry)
        let form: AddPaper = try await room.form("add-paper")
        room.press(heat + "\r")
        #expect(await room.eventually { form.problem == offlineWords })
        #expect(room.field == heat && form.doi == heat && form.mainTitle == "Try Again")
        registry.isOffline = false
        room.press("\r")
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        #expect(form.problem == nil)
    }

    @Test func offlineAPaperCanBeAddedByHand() async throws {
        let registry = FakeRegistry(known)
        registry.isOffline = true
        let room = try await Room(registry: registry)
        let form: AddPaper = try await room.form("add-paper")
        room.press(heat + "\r")
        #expect(await room.eventually { form.problem == offlineWords })
        room.press("\tMy title\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "anonndmy" })
        #expect(room.work.currentPaper?.reference.title == "My title" && room.work.currentPaper?.reference.doi == heat)
    }

    @Test func whatIsTypedIsNeverWrittenOver() async throws {
        let registry = FakeRegistry(known)
        registry.isWaiting = true
        let room = try await Room(registry: registry)
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        #expect(await room.eventually { form.status != nil })
        room.press("\t\tMe, Myself")
        registry.isWaiting = false
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        #expect(room.field == "Me, Myself" && form.details.authors == "Me, Myself" && form.details.year == "2021")
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper != nil })
        let reference = try #require(room.work.currentPaper?.reference)
        #expect(reference.fields["author"] == "Me, Myself" && reference.key == "me2021heat")
        #expect(reference.fields["journaltitle"] == "Cities", "the rest is as it was found")
    }

    @Test func anAnswerToAnotherDOIIsNotTaken() async throws {
        let registry = FakeRegistry([heat: known[heat]!, "10.1000/rain": .init(title: "Rain on roofs", family: "Kim", year: 2019)])
        let room = try await Room(registry: registry)
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        // What came for the first goes when the DOI changes, and a late answer is not heard.
        registry.isWaiting = true
        room.replaceField(with: "10.1000/rain")
        #expect(form.details.title.isEmpty && form.details.year.isEmpty && form.key == nil)
        room.replaceField(with: heat)
        registry.isWaiting = false
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        try await Task.sleep(for: .milliseconds(100))
        #expect(form.details.title == "Heat in cities" && form.key == "lee2021heat")
    }

    /// The one that was chosen last is the one that is filed, under its own name.
    @Test func aSecondPDFNeverGetsTheFirstOnesReference() async throws {
        let registry = FakeRegistry([heat: known[heat]!, rain: rainRecord])
        registry.isWaiting = true
        let room = try await Room(registry: registry)
        let a = try room.pdf("a.pdf") { _ in "Heat in cities\nDOI: 10.1000/heat" }
        let b = try room.pdf("b.pdf") { _ in "Rain on roofs\nDOI: 10.1000/rain" }
        #expect(room.drop([a]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { registry.asked == [heat] })
        #expect(room.drop([b]))
        #expect(await room.eventually { registry.asked == [heat, rain] })
        registry.isWaiting = false
        #expect(await room.eventually { !form.details.title.isEmpty })
        try await Task.sleep(for: .milliseconds(100))
        #expect(form.pdf == b && form.doi == rain && form.details.title == "Rain on roofs" && form.key == "kim2019rain")
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "kim2019rain" })
        #expect(room.paper("lee2021heat") == nil)
        #expect(FileManager.default.contentsEqual(atPath: room.root.appending(path: "kim2019rain/main.pdf").path, andPath: b.path))
    }

    @Test func anotherPDFDoesNotStopALookupByDOI() async throws {
        let registry = FakeRegistry(known)
        registry.isWaiting = true
        let room = try await Room(registry: registry)
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        #expect(await room.eventually { registry.asked == [heat] })
        for name in ["a.pdf", "b.pdf"] { #expect(room.drop([try room.pdf(name) { _ in "Heat in cities" }])) }
        registry.isWaiting = false
        #expect(await room.eventually { form.key == "lee2021heat" })
        #expect(form.pdf?.lastPathComponent == ".b.pdf" && registry.asked == [heat])
    }

    @Test func returnWaitsForTheLookup() async throws {
        let registry = FakeRegistry(known)
        registry.isWaiting = true
        let room = try await Room(registry: registry)
        let before = room.folders
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        room.press("\tHeat\r")
        try await room.settle()
        #expect(room.shell.form === form && room.folders == before && form.status != nil)
        registry.isWaiting = false
        #expect(await room.eventually { room.work.currentPaper != nil })
        let reference = try #require(room.work.currentPaper?.reference)
        #expect(reference.type == "article" && reference.fields["journaltitle"] == "Cities" && reference.title == "Heat")
        #expect(room.registry.asked == [heat])
    }

    @Test func returnAddsNothingWhenTheLookupFails() async throws {
        let registry = FakeRegistry(known)
        registry.isWaiting = true
        registry.isOffline = true
        let room = try await Room(registry: registry)
        let before = room.folders
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        room.press("\tHeat\r")
        registry.isWaiting = false
        #expect(await room.eventually { form.problem == offlineWords })
        try await room.settle()
        #expect(room.folders == before && room.shell.form === form && !form.isWorking)
        // Now the user knows, and may go on without it.
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.reference.title == "Heat" })
        #expect(room.work.currentPaper?.reference.type == "misc" && room.work.currentPaper?.reference.doi == heat)
    }

    /// Whoever goes on typing has not agreed to what will come.
    @Test func typingTakesReturnBack() async throws {
        let registry = FakeRegistry(known)
        registry.isWaiting = true
        let room = try await Room(registry: registry)
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        room.press("\tHeat\r waves")
        registry.isWaiting = false
        #expect(await room.eventually { form.details.year == "2021" })
        try await room.settle()
        #expect(room.shell.form === form && !form.isWorking && form.details.title == "Heat waves")
    }

    @Test func aPaperCanBeAddedByHandWithoutWaiting() async throws {
        let registry = FakeRegistry(known)
        registry.isWaiting = true
        let room = try await Room(registry: registry)
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        #expect(!form.stops.contains { $0.id == "by-hand" })
        room.press("\tHeat")
        #expect(form.stops.contains { $0.id == "by-hand" })
        form.go(to: "by-hand")
        room.press(" ")
        #expect(await room.eventually { room.work.currentPaper?.reference.title == "Heat" })
        #expect(room.work.currentPaper?.reference.type == "misc")
        registry.isWaiting = false
    }

    @Test func whatWasEditedForAnotherPaperIsPointedOut() async throws {
        let room = try await Room(registry: FakeRegistry([heat: known[heat]!, rain: rainRecord]))
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        room.press("\t")
        room.paste("Heat in towns")
        room.press(Room.backTab)
        room.replaceField(with: rain)
        #expect(await room.eventually { form.details.year == "2019" })
        #expect(form.details.authors == "Kim, Ana" && form.details.title.contains("Heat in towns"))
        #expect(form.problem?.contains("title") == true && form.problem?.contains("“Rain on roofs”") == true)
        // Once it is the user's own, nothing more is said.
        form.write(title: "Rain on roofs of tin")
        #expect(form.problem == nil)
    }

    @Test func aSupplementBesideADOIIsPointedOut() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        #expect(await room.eventually { form.key == "lee2021heat" })
        #expect(room.drop([try room.pdf { _ in "Supplementary appendix\nSupplement to: Heat in cities. doi:10.1000/heat" }]))
        #expect(await room.eventually { form.doubt?.contains("supplement") == true })
        #expect(form.key == "lee2021heat" && form.problem == nil && room.registry.asked == [heat])
        // One with a DOI of its own is another paper.
        #expect(room.drop([try room.pdf("rain.pdf") { _ in "Rain on roofs\nDOI: 10.1000/rain" }]))
        #expect(form.doubt == nil)
        #expect(await room.eventually { form.doubt?.contains("10.1000/rain") == true })
        // And its own PDF is no reason for doubt. The first PDF may also be there before the DOI is.
        #expect(room.drop([try room.pdf("heat.pdf") { _ in "Heat in cities\nDOI: 10.1000/heat" }]))
        try await Task.sleep(for: .milliseconds(200))
        #expect(form.doubt == nil && room.registry.asked == [heat])
    }

    @Test func whenEveryKeyIsTakenItIsSaid() async throws {
        let room = try await Room()
        // Folders of another program, which the catalogue does not list.
        var name = "xund" + "heat"
        for _ in 0..<5 {
            try FileManager.default.createDirectory(at: room.root.appending(path: name), withIntermediateDirectories: true)
            name += "x"
        }
        let form: AddPaper = try await room.form("add-paper")
        room.press("\tHeat\tXu, Chi\r")
        #expect(await room.eventually { form.problem?.contains("xundheat") == true })
        #expect(form.problem?.contains("taken") == true && !form.isWorking && room.work.currentPaper == nil)
    }

    @Test func howNamesAreReadStandsBesideTheKey() async throws {
        let room = try await Room()
        let form: AddPaper = try await room.form("add-paper")
        room.press("\tHeat\t")
        room.paste("Xu C, Kohler T, Lenton T")
        #expect(form.names == "Xu; Kohler; Lenton" && form.key == "xundheat")
        room.replaceField(with: "World Health Organization")
        #expect(form.names == "Organization")
        room.replaceField(with: "{World Health Organization}")
        #expect(form.names == "World Health Organization" && form.key == "worldndheat")
    }

    @Test func whatIsNotADOIIsSaid() async throws {
        let room = try await Room()
        let form: AddPaper = try await room.form("add-paper")
        room.press("heat in cities\t")
        #expect(form.problem?.contains("not a DOI") == true && form.focus == "title")
        // It is not dropped in silence either.
        room.press("Heat\r")
        #expect(form.problem?.contains("not a DOI") == true && room.shell.form != nil && !form.isWorking)
    }

    @Test func aDOIThatMayBeAnotherPapersIsLeftOut() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        // The page has another title than the registry gives for the DOI.
        let file = try room.pdf { _ in "Rain on flat roofs of old houses\nDOI: 10.1000/heat" }
        #expect(room.drop([file]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.problem != nil })
        #expect(form.isDoubtful && form.doi == heat && form.details.title.isEmpty && form.mainTitle == "Look Up")
        room.press("\tRain on roofs")
        #expect(form.mainTitle == "Add Paper" && form.stops.contains { $0.id == "use" })
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper != nil })
        #expect(room.work.currentPaper?.reference.doi == nil && room.work.currentPaper?.reference.title == "Rain on roofs")
    }

    @Test func theUserCanSayThatTheDOIIsRight() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        #expect(room.drop([try room.pdf { _ in "Rain on flat roofs of old houses\nDOI: 10.1000/heat" }]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.problem != nil })
        room.press("\tMine\t\t\t")
        form.go(to: "use")
        room.press(" ")
        #expect(await room.eventually { form.details.authors == "Lee, Ana" })
        #expect(form.details.title == "Mine" && !form.isDoubtful && form.mainTitle == "Add Paper")
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.reference.doi == heat })
        #expect(room.work.currentPaper?.reference.title == "Mine")
    }

    @Test func theTallestFormFitsInTheSmallestWindow() async throws {
        let room = try await Room()
        let window = room.window.window
        window.setContentSize(window.minSize)
        #expect(room.drop([try room.pdf { _ in "Supplementary appendix\nSupplement to: Heat. doi:10.1000/heat" }]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.problem != nil })
        let card = NSHostingController(rootView: form.content.frame(width: form.width - 2 * FormCard.margin))
        let height = card.sizeThatFits(in: CGSize(width: form.width, height: .greatestFiniteMagnitude)).height
        // With the title, three lines of a problem and the buttons around it.
        #expect(14 + 2 * FormCard.margin + 40 + height + 70 + 50 < window.minSize.height)
    }

    /// Over an open paper, with a doubt, the paper it goes with, and a lookup that takes its time.
    @Test func theFormWithEveryRowFitsToo() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        _ = try await room.work.store.add(
            Reference(
                type: "article", key: "roe2019rain",
                fields: ["title": String(repeating: "Rain on roofs ", count: 9), "doi": "10.1000/rain"]), pdf: nil)
        #expect(await room.eventually { room.paper("roe2019rain") != nil })
        let window = room.window.window
        window.setContentSize(window.minSize)
        room.open(0)
        #expect(room.drop([try room.pdf { _ in "Supplementary appendix\nSupplement to: Rain. doi:10.1000/rain" }]))
        let form: AddPaper = try await room.formOnShow()
        form.choose(.paper)
        form.write(doi: heat)
        #expect(await room.eventually { form.doubt != nil && form.supplement != nil && form.key == "lee2021heat" })
        #expect(form.offersKinds)
        let card = NSHostingController(rootView: form.content.frame(width: form.width - 2 * FormCard.margin))
        let height = card.sizeThatFits(in: CGSize(width: form.width, height: .greatestFiniteMagnitude)).height
        // One more row for adding without waiting, which is there until the DOI is looked up.
        #expect(14 + 2 * FormCard.margin + 40 + height + 36 + 50 < window.minSize.height, "\(height) of \(window.minSize.height)")
    }

    @Test func aSupplementIsOfferedToItsPaperAndNeverChosen() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        _ = try await room.work.store.add(
            Reference(type: "article", key: "lee2021heat", fields: ["title": "Heat in cities", "author": "Lee, Ana", "doi": heat]), pdf: nil
        )
        #expect(await room.eventually { room.paper("lee2021heat") != nil })
        let file = try room.pdf("more.pdf") { _ in "Supplementary appendix\nSupplement to: Heat in cities. doi:10.1000/heat" }
        #expect(room.drop([file]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.supplement != nil })
        #expect(form.supplement?.title == "Heat in cities" && form.doi.isEmpty && form.focus == "doi")
        room.press("\r")
        #expect(form.kind == .paper && form.problem == "Give the paper a title.", "Return does not add it there")
        form.go(to: "supplement")
        room.press(" ")
        #expect(form.kind == .part && form.owner?.key == "lee2021heat" && form.focus == "label" && form.label == "Main text")
        room.press("Appendix\r")
        #expect(await room.eventually { room.paper("lee2021heat")?.parts.map(\.label) == ["Appendix"] })
        #expect(room.registry.asked.isEmpty)
    }

    /// Whoever lets go of a PDF on the list of papers adds one to it.
    @Test func aDropOnTheCatalogueIsANewPaper() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        room.open(0)
        let list = NSPoint(x: 100, y: 400)
        #expect(room.drop([try room.pdf { _ in "Heat in cities\nDOI: 10.1000/heat" }], at: list))
        let form: AddPaper = try await room.formOnShow()
        #expect(form.kind == .paper && form.offersKinds && form.owner?.key == room.key(0))
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        form.close()
        // Without the list the page reaches to the edge.
        room.work.showsCatalogue = false
        try await room.settle()
        #expect(room.drop([try room.pdf { _ in "More" }], at: list))
        #expect(try await room.formOnShow(as: AddPaper.self).kind == .part)
    }

    /// Return on a PDF that was only just dropped agrees to nothing, as there is nothing to see yet.
    @Test func whatIsFoundInAPDFIsSeenBeforeItIsAdded() async throws {
        let registry = FakeRegistry(known)
        registry.isWaiting = true
        let room = try await Room(registry: registry)
        let before = room.folders
        #expect(room.drop([try room.pdf { _ in "Heat in cities\nDOI: 10.1000/heat" }]))
        let form: AddPaper = try await room.formOnShow()
        room.press("\r")
        #expect(await room.eventually { registry.asked == [heat] })
        registry.isWaiting = false
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        try await room.settle()
        #expect(room.shell.form === form && !form.isWorking && room.folders == before && form.status == nil)
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "lee2021heat" })
    }

    @Test func aTitleEditedForAnotherPDFIsPointedOut() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        #expect(room.drop([try room.pdf("a.pdf") { _ in "Heat in cities\nDOI: 10.1000/heat" }]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        form.write(title: "Heat in towns")
        #expect(room.drop([try room.pdf("b.pdf") { _ in "Rain on roofs" }]))
        #expect(await room.eventually { form.problem?.contains("The title is still as you edited it for another paper.") == true })
        #expect(form.details.title == "Heat in towns" && form.details.authors.isEmpty && form.problem?.contains("No DOI") == true)
        // Once it is the user's own, nothing more is said.
        form.write(title: "Rain on roofs")
        #expect(form.problem == nil)
    }

    @Test func aFailedLookupSaysNothingAboutAnAppendix() async throws {
        let registry = FakeRegistry(known)
        (registry.isOffline, registry.isWaiting) = (true, true)
        let room = try await Room(registry: registry)
        room.open(0)
        #expect(room.drop([try room.pdf { _ in "More" }]))
        let form: AddPaper = try await room.formOnShow()
        form.choose(.paper)
        form.write(doi: heat)
        #expect(await room.eventually { registry.asked == [heat] })
        form.choose(.part)
        registry.isWaiting = false
        try await Task.sleep(for: .milliseconds(200))
        #expect(form.problem == nil)
        form.choose(.paper)
        #expect(form.problem == offlineWords)
        form.choose(.part)
        #expect(form.problem == nil)
        form.choose(.paper)
        #expect(form.problem == offlineWords)
    }

    @Test func droppingOnAnOpenPaperAddsAPart() async throws {
        let room = try await Room()
        room.open(0)
        let before = room.folders
        #expect(room.drop([try room.pdf { _ in "More" }]))
        let form: AddPaper = try await room.formOnShow()
        #expect(form.kind == .part && form.offersKinds && form.label == "Appendix" && form.owner?.key == room.key(0))
        room.press("\r")
        let key = room.key(0)
        #expect(await room.eventually { room.work.current?.part == "appendix" })
        #expect(room.shell.form == nil && room.folders == before)
        #expect(room.paper(key)?.parts.map(\.label) == ["Main text", "Appendix"])
        room.press("ga")
        #expect(room.work.current?.part == "main")
        room.press("ga")
        #expect(room.work.current?.part == "appendix")
    }

    @Test func aDropOnAnOpenPaperCanBeANewPaper() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        room.open(0)
        #expect(room.drop([try room.pdf { _ in "Heat in cities\nDOI: 10.1000/heat" }]))
        let form: AddPaper = try await room.formOnShow()
        try await room.settle()
        #expect(room.registry.asked.isEmpty, "nothing is looked up for an appendix")
        room.press("l")
        #expect(form.kind == .paper)
        #expect(await room.eventually { form.details.title == "Heat in cities" })
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "lee2021heat" })
        #expect(room.paper(room.key(0))?.parts.count == 1)
    }

    @Test func knownDOIOpensThePaper() async throws {
        let room = try await Room()
        let before = room.folders
        try await room.form("add-paper", as: AddPaper.self)
        // As papers of the sample have it, written otherwise.
        room.press("doi:10.1000/SAMPLE.1\r")
        #expect(await room.eventually { room.work.currentPaper?.id == room.key(1) })
        #expect(room.shell.form == nil && room.folders == before && room.work.tabs.count == 1)
    }

    @Test func thePDFOfAKnownPaperGoesToIt() async throws {
        let room = try await Room(registry: FakeRegistry(known))
        _ = try await room.work.store.add(
            Reference(type: "article", key: "lee2021heat", fields: ["title": "Heat in cities", "author": "Lee, Ana", "doi": heat]), pdf: nil
        )
        #expect(await room.eventually { room.paper("lee2021heat") != nil })
        let file = try room.pdf { _ in "Heat in cities\nDOI: 10.1000/heat" }
        #expect(room.drop([file]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.known != nil })
        #expect(form.mainTitle == "Add This PDF to It")
        room.press("\r")
        #expect(await room.eventually { room.paper("lee2021heat")?.parts.map(\.label) == ["Main text"] && room.shell.form == nil })
        // The second time it has one, so nothing is added unless the user says so.
        #expect(room.drop([file]))
        let again: AddPaper = try await room.formOnShow()
        room.press("l")
        #expect(await room.eventually { again.known != nil })
        #expect(again.mainTitle == "Open It")
        room.press("\r")
        #expect(await room.eventually { room.shell.form == nil })
        #expect(room.paper("lee2021heat")?.parts.count == 1)
    }

    @Test func aTabWithoutAPDFShowsTheFirstOneItGets() async throws {
        let room = try await Room()
        room.work.open(Room.xu)
        room.window.catchUp()
        #expect(room.work.current?.part == nil)
        room.picks = try room.pdf { _ in "Niche" }
        let form: AddPaper = try await room.form("add-pdf")
        #expect(!form.offersKinds && form.label == "Main text")
        room.press("\r")
        #expect(await room.eventually { room.work.current?.part == "main" })
        // And one that came from elsewhere.
        let two = room.key(2)
        try FileManager.default.removeItem(at: room.root.appending(path: "\(two)/main.pdf"))
        try Data(#"{"version": 1, "added": "2025-01-01T00:00:00Z", "pdfs": []}"#.utf8).write(
            to: room.root.appending(path: "\(two)/paper.json"))
        #expect(await room.eventually { room.paper(two)?.parts.isEmpty == true })
        room.open(2)
        #expect(room.work.current?.part == nil)
        _ = try await room.work.store.addPDF(try room.pdf("b.pdf") { _ in "B" }, label: "Main text", to: two)
        #expect(await room.eventually { room.work.current?.part == "main" })
    }

    @Test func onlyOnePDFAtATime() async throws {
        let room = try await Room()
        let (one, two) = (try room.pdf("a.pdf") { _ in "A" }, try room.pdf("b.pdf") { _ in "B" })
        #expect(room.drop([one, two]))
        #expect(room.shell.form == nil && room.work.notice?.contains("one PDF at a time") == true)
        // What is not a PDF is said, and not added.
        let words = room.root.appending(path: ".notes.txt")
        try Data("words".utf8).write(to: words)
        #expect(room.drop([words]))
        let form: AddPaper = try await room.formOnShow()
        #expect(await room.eventually { form.problem?.contains("not a PDF") == true })
        #expect(form.pdf == nil)
        // The form that is open takes the next one.
        #expect(room.drop([one]))
        #expect(form.pdf == one && room.shell.form === form)
        room.press(Room.escape)
        #expect(room.shell.form == nil)
        // Not an appendix either.
        room.open(0)
        #expect(room.drop([words]))
        let part: AddPaper = try await room.formOnShow()
        room.press("\r")
        #expect(await room.eventually { part.problem?.contains("not a PDF") == true })
        #expect(room.paper(room.key(0))?.parts.count == 1)
        // Another form is about something else.
        room.press(Room.escape)
        _ = try await room.form("set-groups", as: GroupsForm.self)
        #expect(!room.drop([one]))
    }

    @Test func nothingInTheWindowTakesAFileForItself() async throws {
        let room = try await Room(showsPages: true)
        room.open(0, highlight: "h0")
        _ = try await room.pages()
        room.press("i")
        let box = try #require(await room.box())
        #expect(!box.registeredDraggedTypes.contains(.fileURL))
        let takers = room.views(NSView.self).filter { $0.registeredDraggedTypes.contains(.fileURL) }
        #expect(takers.isEmpty, "\(takers.map { type(of: $0) })")
        room.press(Room.escape)
        try await room.form("add-paper", as: AddPaper.self)
        let editor = try #require(room.window.window.firstResponder as? NSTextView)
        #expect(!editor.registeredDraggedTypes.contains(.fileURL))
    }

    @Test func aFormHasTheKeyboardToItself() async throws {
        let room = try await Room()
        room.open(0)
        let form: AddPaper = try await room.form("add-paper")
        // Round and back again, through the button too.
        let order = form.stops.map(\.id)
        #expect(order == ["doi", "title", "authors", "year", "pdf"])
        for stop in order.dropFirst() + ["doi"] {
            room.press(Room.tab)
            #expect(form.focus == stop && room.hasKeyboard)
        }
        room.press(Room.backTab)
        #expect(form.focus == "pdf" && room.hasKeyboard)
        // No key and no menu reaches what is under it.
        room.press("xgt:")
        room.press("k", .command)
        room.press("n", .command)
        #expect(room.work.tabs.count == 1 && !room.shell.palette.isOpen && room.shell.form === form)
        #expect(room.window.menu.commands.allSatisfy { !room.window.validateMenuItem($0) })
        // Space presses the button.
        room.picks = try room.pdf { _ in "" }
        room.press(" ")
        #expect(await room.eventually { form.pdf != nil })
        room.press("w", .command)
        #expect(room.shell.form == nil && room.work.tabs.count == 1)
        #expect(
            await room.eventually {
                !(room.window.window.firstResponder is FormGround) && !(room.window.window.firstResponder is NSTextView)
            })
        room.press("x")
        #expect(room.work.tabs.isEmpty, "the keys are commands again")
    }

    @Test func theEmptyLibraryOffersToAddAPaper() async throws {
        let room = try await Room(papers: 0, isEmpty: true)
        #expect(await room.eventually { room.work.catalogue.isRead })
        #expect(room.work.registry.command("add-paper")?.isAvailable(room.work) == true)
        #expect(room.drop([try room.pdf { _ in "Words" }]))
        let form: AddPaper = try await room.formOnShow()
        #expect(form.kind == .paper)
        form.close()
        room.press("n", .command)
        #expect(room.shell.form is AddPaper)
    }

    @Test func aKeyThatIsTakenGetsAnotherWord() async throws {
        let room = try await Room(registry: FakeRegistry([heat: .init(title: "Future of trees", family: "Xu", year: 2020)]))
        // Another program's folder, which the catalogue does not list.
        try FileManager.default.createDirectory(at: room.root.appending(path: "xu2020future"), withIntermediateDirectories: true)
        let form: AddPaper = try await room.form("add-paper")
        room.paste(heat)
        #expect(await room.eventually { form.key == "xu2020future" })
        room.press("\r")
        #expect(await room.eventually { room.work.currentPaper?.id == "xu2020futuretrees" })
    }
}
