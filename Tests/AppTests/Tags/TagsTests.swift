import AppKit
import Design
import Kit
import Library
import Support
import Testing

@testable import App

extension AppTests {
    @Test func tagsAreChosenWithTheKeys() async throws {
        let room = try await Room()
        room.open(0)
        let key = room.key(0)
        room.press("t")
        let form: TagsForm = try await room.formOnShow()
        #expect(form.items.count == 12 && form.marked == 0 && form.focus == "tags")
        // Methods, then the second topic, then two in Status, of which only the last stays.
        room.press("l j  ")
        #expect(form.chosen["use"] == ["methods"] && form.chosen["topic"] == [])
        room.press(" jl ")
        #expect(form.chosen["topic"] == ["climate"] && form.chosen["status"]?.count == 1)
        room.press("h ")
        #expect(form.chosen["status"]?.count == 1)
        room.press("\r")
        #expect(await room.eventually { room.shell.form == nil && room.paper(key)?.properties["use"] == .list(["methods"]) })
        #expect(room.paper(key)?.properties["topic"] == .list(["climate"]))
        #expect(room.note(key).contains("use:\n  - methods\n"))
    }

    @Test func typingFindsATagOrMakesOne() async throws {
        let room = try await Room()
        room.open(0)
        let key = room.key(0)
        let form: TagsForm = try await room.form("set-tags")
        room.press("/")
        #expect(room.hasKeyboard && form.focus == "find")
        room.press("disc\r")
        #expect(form.chosen["use"] == ["discussion"] && form.text.isEmpty && form.focus == "find")
        // Only the user knows which classification a new one is for.
        room.press("Migration\r")
        #expect(form.items.allSatisfy(\.isNew) && form.items.count == 3 && form.focus == "tags")
        room.press("j\r")
        #expect(form.chosen["topic"] == ["Migration"] && form.text.isEmpty)
        room.press("\r")
        #expect(await room.eventually { room.paper(key)?.properties["topic"] == .list(["Migration"]) })

        // Offered for the next paper too, in whatever capitals.
        room.open(1)
        let next: TagsForm = try await room.form("set-tags")
        room.press("/migration")
        #expect(next.items.contains { $0.tag.value == "Migration" && !$0.isNew } && next.items[next.marked].tag.value == "Migration")
        room.press("\r\r")
        #expect(await room.eventually { room.paper(room.key(1))?.properties["topic"] == .list(["Migration"]) })

        // And found by it.
        Tag(kind: TagKind.standard[1], value: "Migration").show(in: room.work)
        #expect(room.work.catalogue.search(room.shell.query, group: nil).map(\.id).sorted() == [key, room.key(1)].sorted())
        #expect(Tag.used(in: room.work).map(\.value).sorted() == ["Migration", "discussion"])
    }

    @Test func whatIsTypedIsNotLostOnSaving() async throws {
        let room = try await Room()
        room.open(0)
        let form: TagsForm = try await room.form("set-tags")
        room.press("/climate")
        #expect(form.items.first?.isNew == true && form.marked == 1 && form.unfinished?.contains("climate") == true)
        form.submit()
        #expect(room.shell.form === form && form.problem != nil && form.focus == "find")
        // The new one under another classification can be reached too.
        #expect(form.arrow(-1) && form.marked == 0)
        room.press("\r")
        #expect(form.chosen["use"] == ["climate"] && form.problem == nil)
    }

    @Test func aTagTheUserMadeElsewhereCanBeTakenAway() async throws {
        let room = try await Room()
        room.open(0)
        let key = room.key(0)
        try await room.work.store.setTags([TagChange(name: "use", was: [], now: ["framing"])], of: key)
        #expect(await room.eventually { room.paper(key)?.properties["use"] != nil })
        room.work.configuration = Configuration("tags.topic.hide = true\ntags.status.hide = true", settings: [])
        let form: TagsForm = try await room.form("set-tags")
        #expect(form.items.map(\.tag.value) == ["introduction", "methods", "results", "discussion", "framing"])
        room.press("llll \r")
        #expect(await room.eventually { room.paper(key)?.properties["use"] == nil && room.shell.form == nil })
    }

    @Test func rowsWithTagsAreHigher() async throws {
        let room = try await Room()
        let table = try #require(room.views(NSTableView.self).first)
        let before = table.rect(ofRow: 1).height
        let key = try #require(room.work.catalogue.papers.first?.id)
        try await room.work.store.setTags([TagChange(name: "use", was: [], now: ["methods"])], of: key)
        #expect(await room.eventually { table.rect(ofRow: 1).height == before + PaperCell.tagHeight })
    }

    @Test func theListOfTagsSaysHowManyPapersHaveEach() async throws {
        let room = try await Room()
        for (number, tags) in [["methods", "framing"], ["methods"]].enumerated() {
            try await room.work.store.setTags([TagChange(name: "use", was: [], now: tags)], of: room.key(number))
        }
        try await room.work.store.setTags([TagChange(name: "topic", was: [], now: ["methods"])], of: room.key(0))
        #expect(await room.eventually { Tag.used(in: room.work).count == 3 })
        room.press("T")
        let palette = room.shell.palette
        #expect(await room.eventually { palette.items.count == 3 })
        #expect(palette.items.map(\.title) == ["Use in my paper: methods", "Use in my paper: framing", "Topic: methods"])
        #expect(palette.items.map(\.note) == ["2", "1", "1"])
    }
}
