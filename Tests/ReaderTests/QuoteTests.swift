import Foundation
import Testing

@testable import Reader

private func quote(
    _ text: String, words: DocumentWords = DocumentWords(), isWord: ((String) -> Bool)? = nil
) -> String {
    pageText(text).quote(0..<text.utf16.count, words: words, isWord: isWord)
}

@Test func quoteJoinsSplitWords() {
    #expect(quote("popu-\nlation growth") == "population growth")
    #expect(quote("popu\u{AD}\nlation growth") == "population growth")
    // Both halves are words of the page, so the hyphen is the text's own.
    #expect(quote("low-\nincome and low and income") == "low-income and low and income")
    // Two splits of one word do not make words of its halves.
    #expect(quote("popu-\nlation and popu-\nlation") == "population and population")
    #expect(quote("Sub-\nSaharan") == "Sub-Saharan")
    #expect(quote("2010-\n2015") == "2010-2015")
}

@Test func quoteChangesNothingElse() {
    #expect(quote("  a  b\n c \u{A0}d\n") == "a b c d")
    #expect(quote("“It’s” – ﬁne, naïve 𝑥 - y") == "“It’s” – ﬁne, naïve 𝑥 - y")
    #expect(quote("well-known") == "well-known")
    let page = pageText("the popu-\nlation grows")
    #expect(page.quote(4..<12) == "popula")
    #expect(page.quote(4..<9) == "popu-")
}

@Test func capitalsBeforeASmallLetterKeepTheHyphen() {
    #expect(quote("HIV-\ninfected") == "HIV-infected")
    #expect(quote("SARS-\nCoV-2") == "SARS-CoV-2")
    #expect(quote("T-\ncell") == "T-cell")
}

@Test func thePageShowsHowItWritesAWord() {
    #expect(quote("with-\nout, with or out, without") == "without, with or out, without")
    #expect(quote("co-\nauthor or co-author") == "co-author or co-author")
    #expect(quote("Re-\nuse, reuse, reuse, re-use") == "Reuse, reuse, reuse, re-use")
    #expect(quote("Re-\nuse, re-use, re-use, reuse") == "Re-use, re-use, re-use, reuse")
}

@Test func onlyAHangingHyphenGetsASpace() {
    #expect(quote("low-\nand middle-income") == "low- and middle-income")
    #expect(quote("two-\nto threefold") == "two- to threefold")
    #expect(quote("up-\nto-date") == "up-to-date")
    #expect(quote("face-\nto-face") == "face-to-face")
    #expect(quote("in-\nto, into") == "into, into")
    #expect(quote("Toron-\nto, Toronto") == "Toronto, Toronto")
}

@Test func theDocumentShowsHowItWritesAWord() {
    var words = DocumentWords("cost-effectiveness here\nand cost-effectiveness there")
    words.add(DocumentWords("Costeffectiveness once, reanalysis, \u{FB01}eld-based"))
    #expect(quote("cost-\neffectiveness", words: words) == "cost-effectiveness")
    #expect(quote("Re-\nanalysis", words: words) == "Reanalysis")
    #expect(quote("\u{FB01}eld-\nbased", words: words) == "\u{FB01}eld-based")
    // Neither form is known, and both halves are.
    #expect(quote("cost-\nbased", words: words) == "cost-based")
}

@Test func splitWordsSayNothingOfHowTheyAreWritten() {
    let words = DocumentWords("popu-\nlation low-\n income well-known-\nthing up- and trans-")
    #expect(["popu", "lation", "low", "popu-lation", "population", "low-income", "thing", "trans"].allSatisfy { words.count($0) == 0 })
    #expect(["well", "well-known", "up", "and"].allSatisfy { words.count($0) == 1 })
    #expect(words.count("up-and") == 0)
}

@Test func aDictionarySettlesTheRest() {
    let dictionary: Set = ["age", "standardized", "low", "income", "with", "out", "without", "toronto"]
    func ask(_ text: String) -> String { quote(text) { dictionary.contains($0) } }
    #expect(ask("Age-\nstandardized") == "Age-standardized")
    #expect(ask("low-\nincome and low") == "low-income and low")
    #expect(ask("with-\nout") == "without")
    #expect(ask("Toron-\nto") == "Toronto")
    #expect(ask("low-\nto middle") == "low- to middle")
    #expect(ask("popu-\nlation") == "population")
    // The document knows better.
    #expect(ask("with-\nout, with-out") == "with-out, with-out")
}

@MainActor @Test func theMacKnowsWords() {
    #expect(["population", "colour", "color", "toronto"].allSatisfy(Spelling.isWord))
    #expect(!["popu", "lation", "agestandardized"].contains(where: Spelling.isWord))
}

@Test func aCapitalBeforeAHangingAndIsNotHalfAWord() {
    let text = "B-\nand T-cell"
    let known = DocumentWords("a band of the band")
    #expect(quote(text) == "B- and T-cell")
    #expect(quote(text) { $0 == "band" } == "B- and T-cell")
    #expect(quote(text, words: known) == "B- and T-cell")
    #expect(quote(text, words: known) { $0 == "band" } == "B- and T-cell")
    #expect(quote("HIV-\nor TB-related") == "HIV- or TB-related")
    #expect(quote("B-\nto-T ratio") == "B-to-T ratio")
}

@Test func twoHalvesInCapitalsJoinOnlyToAKnownWord() {
    let isWord = { $0 == "introduction" || $0 == "hiv" || $0 == "aids" }
    #expect(quote("HIV-\nAIDS") == "HIV-AIDS")
    #expect(quote("HIV-\nAIDS", isWord: isWord) == "HIV-AIDS")
    #expect(quote("INTRODUC-\nTION", isWord: isWord) == "INTRODUCTION")
    #expect(quote("INTRODUC-\nTION", words: DocumentWords("Introduction")) == "INTRODUCTION")
}

/// The string has no line break here: only the boxes say that a line starts inside the word.
@Test(arguments: [4, 5]) func aSoftHyphenAtALineEndLeavesNothing(firstOfNextLine: Int) {
    let text = "popu\u{AD}lation growth"
    let units = text.utf16.count
    let bounds = (0..<units).map { unit in
        let isNext = unit >= firstOfNextLine
        return CGRect(x: 100 + 6 * CGFloat(isNext ? unit - firstOfNextLine : unit), y: isNext ? 688 : 700, width: 6, height: 10)
    }
    let page = PageText(string: text, bounds: bounds)
    #expect(page.lines == [0..<firstOfNextLine, firstOfNextLine..<units])
    #expect(page.quote(0..<units) == "population growth")
}

@MainActor @Test func aNumberBeforeAHangingWordKeepsItsHyphen() {
    for (text, clean) in [
        ("10-\nto 14-year", "10- to 14-year"), ("2-\nto 3-fold", "2- to 3-fold"),
        ("5-\nor 10-year", "5- or 10-year"), ("1-\nand 2-year", "1- and 2-year"),
        ("10-\nto-14", "10-to-14"),
    ] {
        #expect(quote(text) == clean)
        #expect(quote(text, isWord: Spelling.isWord) == clean)
        #expect(quote(text) { _ in true } == clean)
    }
    #expect(!["10to", "5or", "2nd", "covid19"].contains(where: Spelling.isWord))
}

@MainActor @Test func aCitationNumberDoesNotHideTheWord() {
    #expect(quote("age-\nadjusted12", isWord: Spelling.isWord) == "age-adjusted12")
    #expect(quote("popu-\nlation12", isWord: Spelling.isWord) == "population12")
    #expect(quote("with-\nout3", isWord: Spelling.isWord) == "without3")
}

/// A page whose text goes on in the next row from one letter on. Soft hyphens and line breaks have no box.
private func page(_ text: String, rowChangesAt change: Int) -> PageText {
    var bounds: [CGRect] = []
    var place = CGPoint(x: 100, y: 700)
    for (unit, code) in text.utf16.enumerated() {
        if unit == change { place = CGPoint(x: 100, y: 688) }
        let hasBox = code != 0xAD && code != 10
        bounds.append(hasBox ? CGRect(origin: place, size: CGSize(width: 6, height: 10)) : .zero)
        if hasBox { place.x += 6 }
    }
    return PageText(string: text, bounds: bounds)
}

/// PDFKit can put the soft hyphen and its line break some letters after the place where the row
/// changes, and gives neither a box.
@Test func aSoftHyphenThatComesLateLeavesNothing() {
    let split = page("the popula\u{AD}\ntion grows", rowChangesAt: 7)
    #expect(split.lines.count == 2)
    #expect(split.lines.last?.lowerBound == 7)
    #expect(split.quote(0..<split.length) == "the population grows")
    #expect(split.quote(4..<9) == "popul")

    // Without a soft hyphen in the same run of letters, another row is another word.
    let apart = page("the popula tion\u{AD}\nal", rowChangesAt: 7)
    #expect(apart.quote(0..<apart.length) == "the pop ula tional")
    let mid = page("the popula\u{AD}tion", rowChangesAt: 7)
    #expect(mid.quote(0..<mid.length) == "the pop ula\u{AD}tion")
}

/// Or some letters before it, with a blank.
@Test func aSoftHyphenThatComesEarlyLeavesNothing() {
    let split = page("the abc\u{AD} defghij grows", rowChangesAt: 13)
    #expect(split.lines.last?.lowerBound == 13)
    #expect(split.quote(0..<split.length) == "the abcdefghij grows")
    #expect(split.quote(4..<12) == "abcdef")
    // The next word begins on the row, or all of it stands there: the hyphen is the author's.
    for change in [9, 17] {
        let other = page("the abc\u{AD} defghij grows", rowChangesAt: change)
        #expect(other.quote(0..<other.length) == (change == 9 ? "the abcdefghij grows" : "the abc\u{AD} defghij grows"))
    }
    let far = page("the abc\u{AD} def ghijkl", rowChangesAt: 15)
    #expect(far.quote(0..<far.length) == "the abc\u{AD} def gh ijkl")
}
