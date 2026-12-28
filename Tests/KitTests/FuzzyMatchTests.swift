import Kit
import Support
import Testing

private func order(_ query: String, _ texts: String...) -> [String] {
    texts.compactMap { text in FuzzyMatch.score(query, in: text).map { (text, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
}

@Test func fuzzyPrefersWordStarts() throws {
    #expect(order("sa", "Close all tabs", "Switch to Appendix") == ["Switch to Appendix", "Close all tabs"])
    #expect(FuzzyMatch.score("zz", in: "Close all tabs") == nil)
    #expect(order("tab", "Start above", "Close tab") == ["Close tab", "Start above"])
    // The best place counts, not the first one.
    #expect(order("app", "a purple map", "a big Appendix") == ["a big Appendix", "a purple map"])
    // Between equals, the shorter.
    #expect(order("open", "Open note in editor", "Open") == ["Open", "Open note in editor"])
}

@Test func fuzzyWords() {
    let paper = "Xu et al. 2020 Future of the human climate niche"
    for query in ["xu niche", "niche xu", "XU 2020", "ftr clim", ""] { #expect(FuzzyMatch.score(query, in: paper) != nil, "\(query)") }
    #expect(FuzzyMatch.score("xu dengue", in: paper) == nil)
    #expect(FuzzyMatch.score("gonzalez", in: "Colón-González et al. 2021") != nil)
    #expect(FuzzyMatch.score("GONZÁLEZ", in: "Colon-Gonzalez") != nil)
    #expect(FuzzyMatch.score("a", in: "") == nil)
    #expect(FuzzyMatch.score("longer than", in: "long") == nil)
}

@Test(.timed) func fuzzyIsQuick() {
    let lines = (0..<2000).map { number in
        let reference = SampleLibrary.paper(number, highlights: 0).reference
        return "\(reference.shortAuthors) \(reference.title)"
    }
    let clock = ContinuousClock()
    for query in ["a", "author climate", "zzzz"] {
        let times = (0..<3).map { _ in clock.measure { for line in lines { _ = FuzzyMatch.score(query, in: line) } } }.sorted()
        // The limit is 50 ms for the app as it is built; a debug build is some 60 times slower.
        #if DEBUG
            #expect(times[1] < .seconds(3))
        #else
            #expect(times[1] < .milliseconds(50))
        #endif
    }
}
