import Foundation
import Support
import Testing

@testable import Library

/// A made-up library in a temporary folder that is gone at the end of the test.
private final class Shelf: Sendable {
    let root: URL
    let store: LibraryStore

    init(papers: Int = 0, highlightsEach: Int = 0) throws {
        root = try SampleLibrary.make(papers: papers, highlightsEach: highlightsEach)
        store = LibraryStore(root: root) { try FileManager.default.removeItem(at: $0) }
    }

    deinit { removeFolder(root) }

    func add(_ key: String, author: String, title: String, date: String = "2020") async throws {
        let fields = ["author": author, "title": "{\(title)}", "date": date]
        _ = try await store.add(Reference(type: "article", key: key, fields: fields), pdf: nil)
    }
}

private func paper(_ key: String, title: String = "", text: String? = nil, added: Double = 0) -> Paper {
    let highlights = text.map {
        [Highlight(id: "h1", part: "main", page: 0, rects: [], start: 0, length: 1, colour: 1, text: $0, created: .now)]
    }
    return Paper(
        reference: Reference(type: "article", key: key, fields: ["title": title]), highlights: highlights ?? [],
        added: Date(timeIntervalSinceReferenceDate: added))
}

@MainActor @Test func searchFindsThoughtsAndIgnoresAccents() async throws {
    let shelf = try Shelf()
    try await shelf.add("colon2021dengue", author: "Colón-González, Felipe J. and Sewe, Maquins", title: "Dengue and heat", date: "2021")
    try await shelf.add("xu2020future", author: "Xu, Chi", title: "Future of the human niche")
    let mark = Highlight(
        id: "h1", part: "main", page: 0, rects: [], start: 0, length: 5, colour: 1, text: "mean annual temperature", created: .now)
    try await shelf.store.setHighlights([mark], was: [], in: "xu2020future")
    _ = try await shelf.store.setThought("Compare with Nairobi", for: "h1", in: "xu2020future", was: nil)
    try await shelf.store.setGroups(["Aim 2"], was: [], of: "xu2020future")

    let catalogue = Catalogue(store: shelf.store)
    await catalogue.loaded()
    func found(_ query: String, group: String? = nil) -> [String] { catalogue.search(query, group: group).map(\.id) }

    #expect(found("colon") == ["colon2021dengue"])
    #expect(found("GONZÁLEZ colón") == ["colon2021dengue"])
    #expect(found("nairobi") == ["xu2020future"])
    #expect(found("annual") == ["xu2020future"])
    #expect(found("2021 deng") == ["colon2021dengue"])
    #expect(found("xu2020f") == ["xu2020future"])
    #expect(found("sewe") == ["colon2021dengue"])
    // Every word has to be there.
    #expect(found("xu dengue") == [])
    #expect(found("", group: "Aim 2") == ["xu2020future"])
    #expect(found("dengue", group: "Aim 2") == [])
    #expect(found("xu", group: "Aim 3") == [])
    #expect(found("  ") == catalogue.papers.map(\.id))
    #expect(catalogue.papers.count == 2)
}

@Test(arguments: [
    ("Søren Łukasz", "soren lukasz"), ("Weiß", "weiss"), ("e\u{301}tude", "etude"), ("ﬁnal", "final"),
    ("co\u{AD}operate", "cooperate"), ("O’Neill", "o'neill"), ("1990–2020", "1990-2020"), ("β Σ", "β σ"), ("気候", "気候"),
    ("“ÉTÉ”—a\u{328}\u{301}ﬀ… 5 µm²!", "\"ete\"-aff... 5 μm2!"),
])
func folding(_ text: String, _ plain: String) {
    #expect(String(decoding: SearchText.fold(text), as: UTF8.self) == plain)
}

@MainActor @Test func newestFirstWithAStableOrder() async throws {
    let shelf = try Shelf(papers: 3)
    let catalogue = Catalogue(store: shelf.store)
    await catalogue.loaded()
    #expect(catalogue.papers.map(\.id) == (0..<3).reversed().map { SampleLibrary.paper($0, highlights: 0).id })

    catalogue.apply([paper("b", added: 5), paper("c", added: 9), paper("a", added: 5)].map(Catalogue.Entry.init), for: ["a", "b", "c"])
    #expect(catalogue.papers.suffix(3).map(\.id) == ["c", "a", "b"])
    catalogue.apply([Catalogue.Entry(paper("b", title: "New", added: 5))], for: ["b"])
    #expect(catalogue.papers.suffix(3).map(\.id) == ["c", "a", "b"])
}

@MainActor @Test func summaryHoldsWhatARowShows() async throws {
    let shelf = try Shelf()
    try await shelf.add("a2020b", author: "Xu, Chi and Kohler, Tim and Lenton, Tim", title: "Urban {CO$_2$} \\& heat")
    let catalogue = Catalogue(store: shelf.store)
    await catalogue.loaded()
    let summary = try #require(catalogue.summary("a2020b"))
    #expect(summary.authors == ["Xu", "Kohler", "Lenton"])
    #expect(summary.shortAuthors == "Xu et al.")
    #expect(summary.year == 2020)
    #expect(summary.title == catalogue.paper("a2020b")?.reference.title)
    #expect(summary.line == "Xu et al. 2020 \(summary.title)")
    #expect(catalogue.summary("nobody") == nil)
}

@MainActor @Test func followsChangesAndLeavesTheOtherPapersAlone() async throws {
    let shelf = try Shelf(papers: 3, highlightsEach: 2)
    let catalogue = Catalogue(store: shelf.store)
    await catalogue.loaded()
    let keys = catalogue.papers.map(\.id)
    let before = keys.map { catalogue.entry($0) }

    _ = try await shelf.store.setThought("zebra crossing", for: "h1", in: keys[1], was: nil)
    #expect(await eventually { catalogue.search("zebra", group: nil).map(\.id) == [keys[1]] })
    #expect(catalogue.entry(keys[0]) === before[0])
    #expect(catalogue.entry(keys[1]) !== before[1])
    #expect(catalogue.entry(keys[2]) === before[2])
    #expect(catalogue.papers.map(\.id) == keys)

    try await shelf.add("new2026paper", author: "New, Ann", title: "Quokka")
    #expect(await eventually { catalogue.papers.first?.id == "new2026paper" })
    try await shelf.store.remove("new2026paper")
    #expect(await eventually { catalogue.papers.map(\.id) == keys })
    #expect(catalogue.paper("new2026paper") == nil)
    #expect(catalogue.search("quokka", group: nil).isEmpty)
}

@MainActor @Test func aPaperJustAddedCanBeWaitedFor() async throws {
    let shelf = try Shelf(papers: 1)
    let catalogue = Catalogue(store: shelf.store)
    try await shelf.add("new2026paper", author: "New, Ann", title: "Quokka")
    #expect(await catalogue.arrival(of: "new2026paper")?.id == "new2026paper")
    #expect(catalogue.paper("new2026paper") != nil)
    #expect(await catalogue.arrival(of: "nobody") == nil)
}

@MainActor @Test func aFolderOutOfReachAtLaunchIsReadWhenItComesBack() async throws {
    let shelf = try Shelf(papers: 2)
    let away = shelf.root.appendingPathExtension("away")
    try FileManager.default.moveItem(at: shelf.root, to: away)
    let catalogue = Catalogue(store: shelf.store)
    await catalogue.loaded()
    #expect(catalogue.papers.isEmpty && !catalogue.isRead)

    try FileManager.default.moveItem(at: away, to: shelf.root)
    #expect(await eventually { catalogue.isRead })
    #expect(catalogue.papers.count == 2)
    // From then on it is watched like any other.
    let key = SampleLibrary.paper(0, highlights: 0).id
    try FileManager.default.removeItem(at: shelf.root.appending(path: key))
    #expect(await eventually { catalogue.paper(key) == nil })
}

@MainActor @Test func emptyIsNotTheSameAsOutOfReach() async throws {
    let shelf = try Shelf()
    let empty = Catalogue(store: shelf.store)
    await empty.loaded()
    #expect(empty.isRead && empty.papers.isEmpty)

    // An empty library that comes back has no paper to tell of, but it is there.
    try FileManager.default.removeItem(at: shelf.root)
    let late = Catalogue(store: LibraryStore(root: shelf.root))
    await late.loaded()
    #expect(!late.isRead)
    try FileManager.default.createDirectory(at: shelf.root, withIntermediateDirectories: true)
    #expect(await eventually { late.isRead })
    #expect(late.papers.isEmpty)
}

@MainActor @Test func catalogueIsReleasedWhileListening() async throws {
    let shelf = try Shelf(papers: 1)
    weak var gone: Catalogue?
    do {
        let catalogue = Catalogue(store: shelf.store)
        await catalogue.loaded()
        gone = catalogue
    }
    #expect(await eventually { gone == nil })
}

/// Not a speed gate, which is a later task's, but a letter must never be noticed.
@MainActor @Test(.timed) func searchIsQuickInABigLibrary() async throws {
    let shelf = try Shelf()
    let catalogue = Catalogue(store: shelf.store)
    await catalogue.loaded()
    let papers = (0..<2000).map { SampleLibrary.paper($0, highlights: 20) }
    let clock = ContinuousClock()
    catalogue.apply(await Catalogue.entries(for: papers), for: Set(papers.map(\.id)))
    for (query, isFound) in [("c", true), ("climate", true), ("zzzz", false)] {
        var isEmpty = false
        let times = (0..<20).map { _ in clock.measure { isEmpty = catalogue.search(query, group: nil).isEmpty } }.sorted()
        #expect(isEmpty != isFound)
        #expect(times[10] < .milliseconds(50))
    }
}

/// Asked on the interface thread while the user types a DOI.
@MainActor @Test(.timed) func aDOIIsFoundAtOnceInABigLibrary() async throws {
    let shelf = try Shelf()
    let catalogue = Catalogue(store: shelf.store)
    await catalogue.loaded()
    let papers = (0..<2000).map { number in
        var paper = SampleLibrary.paper(number, highlights: 0)
        paper.reference.fields["doi"] = "https://doi.org/10.1000/Big.\(number)"
        return paper
    }
    let clock = ContinuousClock()
    catalogue.apply(await Catalogue.entries(for: papers), for: Set(papers.map(\.id)))
    #expect(catalogue.key(doi: "doi:10.1000/BIG.1999") == papers[1999].id && catalogue.key(doi: "10.1000/big.2000") == nil)
    let times = (0..<20).map { _ in clock.measure { _ = catalogue.key(doi: "10.1000/big.1999") } }.sorted()
    #expect(times[10] < .milliseconds(5))
    // One that is gone, and two that have the same.
    catalogue.apply([], for: [papers[5].id])
    #expect(catalogue.key(doi: "10.1000/big.5") == nil)
    var twin = papers[7]
    twin.reference.key = "a-twin"
    catalogue.apply([Catalogue.Entry(twin)], for: ["a-twin"])
    #expect(catalogue.key(doi: "10.1000/big.7") == "a-twin", "the first by name")
}

@MainActor @Test func problemsOfTheLibraryComeWithoutAChangedPaper() async throws {
    let root = try SampleLibrary.make(papers: 1, highlightsEach: 0)
    defer { removeFolder(root) }
    let catalogue = Catalogue(store: LibraryStore(root: root))
    await catalogue.loaded()
    #expect(catalogue.problems.isEmpty)
    try FileManager.default.createDirectory(at: root.appending(path: "a paper 2"), withIntermediateDirectories: true)
    try Data("@misc{a, title = {A}}".utf8).write(to: root.appending(path: "a paper 2/entry.bib"))
    for _ in 0..<500 where catalogue.problems.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    #expect(catalogue.problems.count == 1 && catalogue.papers.count == 1)
}

@MainActor @Test func aPaperIsFoundByItsDOIHoweverItIsWritten() async throws {
    let root = try SampleLibrary.make(papers: 2, highlightsEach: 0)
    defer { removeFolder(root) }
    let catalogue = Catalogue(store: LibraryStore(root: root))
    await catalogue.loaded()
    let key = SampleLibrary.paper(1, highlights: 0).id
    #expect(catalogue.key(doi: "https://doi.org/10.1000/SAMPLE.1") == key && catalogue.key(doi: "10.1000/sample.1") == key)
    #expect(catalogue.key(doi: "10.1000/sample") == nil)
}
