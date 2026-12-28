import Foundation
import Library
import PDFKit
import Support
import Testing

@testable import Reader

// MARK: Helpers

private func pdf(_ pages: [String], columns: Int = 1) throws -> PDFDocument {
    try #require(PDFDocument(data: SamplePDF.make(pages: pages.count, columns: columns) { pages[$0] }))
}

/// A highlight as the reader makes it.
/// - Parameter turn: which of the places on the page where the words stand, from 0.
private func mark(_ words: String, on page: Int, of document: PDFDocument, turn: Int = 0, id: String = "a", colour: Int = 3) throws
    -> Highlight
{
    let text = PageText(page: try #require(document.page(at: page)))
    let places = SqueezedText(text.string).places(of: SqueezedText(words).bytes)
    try #require(places.count > turn)
    var range = SqueezedText(text.string).range(of: places[turn])
    if words.hasSuffix("-") { range = range.lowerBound..<range.upperBound + 1 }
    return Highlight(
        id: id, part: "main", page: page, rects: text.rects(for: range), start: range.lowerBound, length: range.count,
        colour: colour, text: text.quote(range), created: Date(timeIntervalSinceReferenceDate: 1))
}

/// The words under the rectangles, which must be right as well as the offsets.
private func covered(_ highlight: Highlight, in document: PDFDocument) -> String {
    guard let page = document.page(at: highlight.page) else { return "" }
    return highlight.rects.compactMap { rect in
        page.selection(for: rect.frame.insetBy(dx: 0.5, dy: rect.h / 4))?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
    }.joined(separator: " ")
}

private func said(_ highlight: Highlight, in document: PDFDocument) -> String {
    guard let string = document.page(at: highlight.page)?.string, let start = highlight.start, let length = highlight.length else {
        return ""
    }
    return (string as NSString).substring(with: NSRange(location: start, length: length))
}

private let filler = "Towns grow along slow rivers and then stop growing for a while. "
private let passage = "Heat kills more people in cities that have few trees"

// MARK: Tests

@Suite struct RelocateTests {
    @Test func movedOnePageLater() throws {
        let old = try pdf([filler + passage + ". " + filler, "The end."])
        let new = try pdf(["A new cover.", filler + passage + ". " + filler, "The end."])
        let was = try mark(passage, on: 0, of: old)
        let (found, lost) = relocate([was], in: new, from: old)
        #expect(lost.isEmpty)
        let now = try #require(found.first)
        #expect(now.page == 1)
        #expect((now.id, now.part, now.colour, now.text, now.created) == (was.id, was.part, was.colour, was.text, was.created))
        #expect(said(now, in: new).split(whereSeparator: \.isWhitespace).joined(separator: " ") == passage)
        #expect(covered(now, in: new) == passage)
    }

    @Test func movedToAnotherColumn() throws {
        let long = String(repeating: filler, count: 45)
        let old = try pdf([passage + ". " + long], columns: 2)
        let new = try pdf([long + passage + ". " + filler], columns: 2)
        let was = try mark(passage, on: 0, of: old)
        let now = try #require(relocate([was], in: new, from: old).found.first)
        #expect(was.rects.allSatisfy { $0.x < 290 } && now.rects.allSatisfy { $0.x > 300 })
        #expect(covered(now, in: new) == passage)
    }

    @Test func textThatIsGoneIsLostAndNamed() throws {
        let old = try pdf([passage + ". " + filler])
        let new = try pdf([filler + "Heat kills fewer people in cities that have few trees."])
        let result = relocate(
            [try mark(passage, on: 0, of: old, id: "gone"), try mark("slow rivers and then stop growing", on: 0, of: old, id: "there")],
            in: new, from: old)
        #expect(result.lost == ["gone"])
        #expect(result.found.map(\.id) == ["there"])
    }

    /// Four times the same words, and one page put in front.
    @Test func repeatedTextGoesByTheWordsAroundIt() throws {
        let pages = ["north", "south", "east", "west"].map {
            "In the \($0) of the country it was dry. \(passage). So says the \($0) office."
        }
        let old = try pdf(pages)
        let new = try pdf(["A new cover."] + pages)
        let marks = try (0..<4).map { try mark(passage, on: $0, of: old, id: "h\($0)") }
        let (found, lost) = relocate(marks, in: new, from: old)
        #expect(lost.isEmpty)
        #expect(found.map(\.page) == [1, 2, 3, 4])
    }

    @Test func repeatedTextOnOnePage() throws {
        let text = "In spring it was dry. \(passage). In autumn it was wet. \(passage). Then came winter."
        let old = try pdf([text])
        let new = try pdf([filler + text])
        let result = relocate([try mark(passage, on: 0, of: old, turn: 1)], in: new, from: old)
        let now = try #require(result.found.first)
        let place = try #require(new.page(at: 0)?.string as NSString?).range(of: "In autumn").location
        #expect(try #require(now.start) > place)
    }

    /// Kenya's number was corrected, and Peru's is now what Kenya's was.
    @Test func aNumberDoesNotMoveToAnotherCountry() throws {
        let after = " The other causes were much less common in both of the years that we could study."
        let old = try pdf(["In Kenya there were 4.7 million (95% UI 4.2 to 5.1) deaths in 2019." + after])
        let new = try pdf([
            "In Kenya there were 4.9 million (95% UI 4.4 to 5.3) deaths in 2019. In Peru there were 4.7 million (95% UI 3.9 to 5.6) deaths in 2021."
                + after
        ])
        #expect(relocate([try mark("4.7", on: 0, of: old)], in: new, from: old).lost == ["a"])
        #expect(relocate([try mark("4.7 million", on: 0, of: old)], in: new, from: old).lost == ["a"])

        // The more of a sentence is a formula, the less it proves.
        func sentence(_ country: String, _ number: String) -> String {
            "In \(country) in the year 2019 there were an estimated \(number) million (95% UI 4.2 to 5.1) deaths among adults."
        }
        let one = try pdf([sentence("Kenya", "4.7") + after])
        let two = try pdf([sentence("Kenya", "4.9") + " " + sentence("Peru", "4.7") + after])
        #expect(relocate([try mark("4.7", on: 0, of: one)], in: two, from: one).lost == ["a"])
        let same = try pdf(["Cover", sentence("Peru", "4.9") + " " + sentence("Kenya", "4.7") + after])
        #expect(relocate([try mark("4.7", on: 0, of: one)], in: same, from: one).found.count == 1)
    }

    /// The same sentence about another country or year is new, so the old file does not know it.
    @Test func aPassageDoesNotMoveToTheSameSentenceAboutAnother() throws {
        func rates(_ country: String, _ number: Int) -> String {
            "In \(country), age-standardised death rates fell by \(number)% between 1990 and 2019, and men had higher rates than women. "
        }
        let old = try pdf([filler + rates("Kenya", 5) + filler])
        let new = try pdf([filler + rates("Kenya", 6) + rates("Peru", 5) + filler])
        let rest = "age-standardised death rates fell by 5% between 1990 and 2019"
        #expect(relocate([try mark(rest, on: 0, of: old)], in: new, from: old).lost == ["a"])
        // The country is 56 letters away, which counts with a number in the passage.
        let men = "men had higher rates than women"
        let three = try pdf([(filler + rates("Kenya", 5) + filler).replacing(men, with: men + " by 3%")])
        let four = try pdf([(filler + rates("Kenya", 6) + rates("Peru", 5) + filler).replacing(men, with: men + " by 3%")])
        #expect(relocate([try mark(men + " by 3%", on: 0, of: three)], in: four, from: three).lost == ["a"])
        let moved = try pdf(["Cover", filler + rates("Peru", 6) + filler + rates("Kenya", 5) + filler])
        #expect(relocate([try mark(rest, on: 0, of: old), try mark(men, on: 0, of: old, id: "b")], in: moved, from: old).found.count == 2)

        func deaths(_ number: String, _ year: Int) -> String { "In all, there were an estimated \(number) deaths in \(year). " }
        let (was, corrected) = ("4.7 million (95% UI 4.2 to 5.1)", "4.9 million (95% UI 4.4 to 5.3)")
        let one = try pdf([filler + deaths(was, 2019) + filler])
        let two = try pdf([filler + deaths(corrected, 2019) + deaths(was, 2021) + filler])
        #expect(relocate([try mark("there were an estimated \(was) deaths", on: 0, of: one)], in: two, from: one).lost == ["a"])
    }

    /// Without a number only the nearest letters count.
    @Test func aPassageWithoutANumberNeedsTheNearestLetters() throws {
        func text(_ country: String, _ next: String) -> String {
            filler + "In \(country), in all of the years, men had higher rates than women. " + next
        }
        let old = try pdf([text("Kenya", filler)])
        let was = try mark("men had higher rates than women", on: 0, of: old)
        #expect(relocate([was], in: try pdf([text("Peru", "Nobody knows why this is so in the hills.")]), from: old).lost == ["a"])
        #expect(
            relocate([was], in: try pdf(["Cover", text("Kenya", "Nobody knows why this is so in the hills.")]), from: old).found.count == 1)
    }

    /// They differ only where the sentence is still compared, and the other places of the old file are not.
    @Test func placesThatDifferFartherAwayAreFoundInTheSameFile() throws {
        let words = "there were 4.7 million deaths"
        func sentence(_ country: String) -> String {
            "In \(country), as in all of the other countries that we could visit during those long years, \(words) "
                + "among the adults who lived in the towns along the rivers. "
        }
        let document = try pdf([filler + sentence("Kenya") + filler + sentence("Peru") + filler])
        let marks = try (0..<2).map { try mark(words, on: 0, of: document, turn: $0, id: "\($0)") }
        let (found, lost) = relocate(marks, in: document, from: document)
        #expect(lost.isEmpty && found == marks)
        // If one of them is gone, the other does not take its place.
        let one = try pdf([filler + sentence("Peru") + filler])
        #expect(relocate(marks, in: one, from: document).lost == ["0"])
    }

    /// A sentence may have got a new beginning, which its old one does not show.
    @Test func aNewBeginningOfTheSentenceCounts() throws {
        let old = try pdf([filler + "Men had higher rates than women in every year. " + filler])
        let new = try pdf([filler + "In Peru, men had higher rates than women in every year. " + filler])
        for words in ["Men had higher rates than women", "had higher rates than women"] {
            #expect(relocate([try mark(words, on: 0, of: old)], in: new, from: old).lost == ["a"], "\(words)")
        }
    }

    /// What follows these points belongs to the sentence, and it differs.
    @Test(arguments: [
        ("a rise of 4", "4.7 per cent", "4.9 per cent"), ("as shown by Smith et al.", " Kenya had most", " Peru had most"),
        ("as was seen before, e.g.", " Kenya had most", " Peru had most"), ("as can be seen in Fig.", " 2 for Kenya", " 3 for Peru"),
        ("as was said by J.", " Kenyatta in town", " Peruzzi in town"), ("the rate in the U.S.", " Navy was high", " Army was high"),
        ("as can be seen in Figure 2.", " Kenya had most", " Peru had most"),
        ("as is shown (Fig. 2.", " Kenya had most)", " Peru had most)"),
        ("as is said in Table S1.", " Kenya had most", " Peru had most"), ("as is told in No. 14.", " Kenya had most", " Peru had most"),
        ("also on the Cayman Is.", " Kenya had most", " Peru had most"), ("as is said in Demogr Rev.", " Kenya had most", " Peru had most"),
        ("as is said in Stat Ann.", " Kenya had most", " Peru had most"), ("as is known in the Fed.", " Kenya had most", " Peru had most"),
    ]) func aPointInsideASentenceDoesNotEndIt(point: String, was: String, now: String) throws {
        let start = "The rivers were long and slow in that year and "
        func text(_ after: String) -> String {
            filler + start + "towns grew by 5% a year, " + point + (point.hasSuffix("4") ? String(after.dropFirst()) : after) + ". "
                + filler
        }
        let (old, new, same) = (try pdf([text(was)]), try pdf([text(now)]), try pdf(["Cover", text(was)]))
        let mark = try mark("towns grew by 5%", on: 0, of: old)
        #expect(relocate([mark], in: new, from: old).lost == ["a"])
        #expect(relocate([mark], in: same, from: old).found.count == 1)
    }

    /// The highlight ends where its sentence does, so the next one may be another.
    @Test(arguments: ["", ".", ".12", "?", ".”"]) func aRewrittenNeighbourDoesNotLoseASentence(end: String) throws {
        let mark = end.isEmpty ? "." : end
        let before = "It was a very dry summer in all of the towns that we saw. "
        let old = try pdf([before + passage + mark + " Then the rivers came back and the towns grew. " + filler])
        let new = try pdf(["Cover", before + passage + mark + " Nobody expected rain, and more trees were planted. " + filler])
        let now = try #require(relocate([try Self.make(passage + end, old)], in: new, from: old).found.first)
        #expect(now.page == 1 && covered(now, in: new).hasPrefix("Heat kills"))
        // With both neighbours rewritten nothing is left to know it by.
        let alone = try pdf(["Cover", filler + passage + mark + " Now the rain returned at last. " + filler])
        #expect(relocate([try Self.make(passage + end, old)], in: alone, from: old).lost == ["a"])
        // The sentence before may be the one that was rewritten.
        let other = try pdf([
            "Cover", "Nobody had seen that. " + passage + mark + " Then the rivers came back and the towns grew. " + filler,
        ])
        #expect(relocate([try Self.make(passage + end, old)], in: other, from: old).found.count == 1)
    }

    private static func make(_ words: String, _ document: PDFDocument) throws -> Highlight { try mark(words, on: 0, of: document) }

    /// The sentence goes on over the page, and ends with the last word of one.
    @Test func sentencesAtPageBreaks() throws {
        func pages(_ country: String, _ next: String) -> [String] {
            [filler + "In the long and dry summer of that year men had higher rates than women", "in \(country). \(next)"]
        }
        let old = try pdf(pages("Kenya", filler))
        let words = "men had higher rates than women"
        #expect(relocate([try mark(words, on: 0, of: old)], in: try pdf(pages("Peru", filler)), from: old).lost == ["a"])
        #expect(
            relocate([try mark(words, on: 0, of: old)], in: try pdf(["Cover"] + pages("Kenya", "Nothing else is the same.")), from: old)
                .found.count == 1)

        let first = filler + "In the long and dry summer of that year \(words)."
        let whole = try pdf([first, "Rivers are long."])
        #expect(relocate([try mark(words, on: 0, of: whole)], in: try pdf([first, "Trees are tall."]), from: whole).found.count == 1)
    }

    /// Everything that agrees is on one side of the word.
    @Test func shortTextNeedsAgreementOnBothSides() throws {
        let after = " was the leading risk factor for early deaths in every one of the regions."
        let old = try pdf([filler + "Among men smoking" + after])
        let new = try pdf([filler + "In a town far away, smoking" + after])
        #expect(relocate([try mark("smoking", on: 0, of: old)], in: new, from: old).lost == ["a"])
    }

    /// The old file had the words twice, and the new one has only the other.
    @Test func aRepeatedPassageDoesNotMoveToItsTwin() throws {
        let words = "smoking was the leading risk factor for deaths, with 812 deaths"
        let kenya = "Among people aged 15 to 49 years in Kenya, \(words). ", peru = "Among people aged 15 to 49 years in Peru, \(words). "
        let old = try pdf([kenya + filler + peru + filler])
        let new = try pdf([filler + peru + filler])
        let marks = [try mark(words, on: 0, of: old, id: "kenya"), try mark(words, on: 0, of: old, turn: 1, id: "peru")]
        let result = relocate(marks, in: new, from: old)
        #expect(result.lost == ["kenya"] && result.found.map(\.id) == ["peru"])

        // The twin is on a page without a highlight.
        let abstract = "Abstract. We studied towns. \(passage). We conclude that trees help."
        let results = "Results. After five summers we knew more. \(passage). The table shows every city."
        let paper = try pdf([abstract, filler, results])
        let shorter = try pdf([filler, results])
        #expect(relocate([try mark(passage, on: 0, of: paper)], in: shorter, from: paper).lost == ["a"])
        #expect(relocate([try mark(passage, on: 2, of: paper)], in: shorter, from: paper).found.map(\.page) == [1])
    }

    /// Nothing around them tells them apart, so only their number and order do.
    @Test func twinsWithTheSameSurroundings() throws {
        let block = filler + passage + ". " + filler
        let old = try pdf([filler + block + block + block])
        let marks = try (0..<3).map { try mark(passage, on: 0, of: old, turn: $0, id: "\($0)") }
        let same = relocate(marks, in: try pdf(["Cover", filler + block + block + block]), from: old)
        #expect(same.found.map(\.id) == ["0", "1", "2"] && same.found.compactMap(\.start) == same.found.compactMap(\.start).sorted())
        #expect(Set(same.found.compactMap(\.start)).count == 3)
        let fewer = relocate(marks, in: try pdf(["Cover", filler + block + block]), from: old)
        #expect(fewer.lost == ["0", "1", "2"])
    }

    /// Without the old file nothing tells one place from another, so only the very same place counts.
    @Test func withoutTheOldFileOnlyTheSamePlaceCounts() throws {
        let old = try pdf([filler + passage + ". " + filler, passage])
        let marks = [try mark(passage, on: 0, of: old, id: "first"), try mark(passage, on: 1, of: old, id: "second")]
        let again = relocate(marks, in: old)
        #expect(again.lost.isEmpty && again.found == marks)
        #expect(relocate(marks, in: try pdf(["Cover", filler + passage + "."])).lost == ["first", "second"])
    }

    @Test func shortAndCommonTextIsLostWithoutAClearWinner() throws {
        let old = try pdf([filler + filler, filler])
        let new = try pdf(["A new start. " + filler + filler, "Another page. " + filler + filler + filler])
        for word in ["and", "slow rivers"] {
            let was = try mark(word, on: 0, of: old)
            #expect(relocate([was], in: new, from: old).lost == ["a"])
        }
        // A short text that is there once, but with other words around it, is another one.
        let one = try pdf(["The result was 4.7 per year in the towns we saw first."])
        let other = try pdf(["We paid 4.7 million for all of the maps in this report."])
        #expect(relocate([try mark("4.7", on: 0, of: one)], in: other, from: one).lost == ["a"])
        let same = try pdf(["Cover", "The result was 4.7 per year in the towns we saw first."])
        #expect(relocate([try mark("4.7", on: 0, of: one)], in: same, from: one).found.map(\.page) == [1])
    }

    /// The words are there, but they say something else.
    @Test func partOfAnotherWordOrNumberIsNotAMatch() throws {
        let pairs = [
            ("significant effect of heat on births in every city", "We saw a ", "We saw an in"),
            ("the number of births fell in all of the cities by 5", "Here ", "Here "),
            ("0.5 per cent more births for every degree of heat", "It was ", "It was -"),
            ("0.5 per cent more births for every degree of heat", "It was ", "It was 1"),
        ]
        for (number, (words, before, after)) in pairs.enumerated() {
            let old = try pdf([before + words + " per year."])
            let new = try pdf([after + words + (number == 1 ? ".3 per year." : " per year.")])
            let was = try mark(words, on: 0, of: old)
            #expect(relocate([was], in: new, from: old).lost == ["a"], "\(words)")
            #expect(relocate([was], in: new).lost == ["a"], "\(words)")
        }
        // The mouse can stop in the middle of a word, and then it was so before too.
        let old = try pdf(["Cities with many trees have fewer deaths from heat than others."])
        let new = try pdf(["Cover", "Cities with many trees have fewer deaths from heat than others."])
        #expect(relocate([try mark("ties with many trees have fewer dea", on: 0, of: old)], in: new, from: old).found.count == 1)
    }

    @Test func hyphensAtLineEnds() throws {
        let old = try pdf([
            "We saw that popu-\nlation growth in low-\nincome countries is slowing down.", "The low-income, low and income.",
        ])
        let new = try pdf(["We saw that population growth in low-income countries is slow-\ning down."])
        let was = try mark("population growth in low-income countries is slowing", on: 0, of: old)
        #expect(
            was.text == "population growth in low-income countries is slowing"
                || was.text == "population growth in lowincome countries is slowing")
        let now = try #require(relocate([was], in: new, from: old).found.first)
        #expect(said(now, in: new) == "population growth in low-income countries is slow-\ning")
        #expect(now.rects.count == 2)
        // And back, where the stored text has no hyphen.
        let back = try mark("population growth in low-income countries is slowing", on: 0, of: new)
        #expect(relocate([back], in: old, from: new).found.count == 1)
    }

    /// The first half of a word that went on over the page.
    @Test func textThatEndsWithASplitWord() throws {
        let old = try pdf(["We counted births in the whole popu-", "lation of the town."])
        let new = try pdf(["We counted births in the whole population of the town."])
        let was = try mark("births in the whole popu-", on: 0, of: old)
        #expect(was.text.hasSuffix("popu-"))
        #expect(relocate([was], in: new, from: old).found.map { said($0, in: new) } == ["births in the whole popu"])
    }

    @Test func turnedAndCutPages() throws {
        let old = try pdf([filler + passage + "."])
        let data = try SamplePDF.make(pages: 2) { $0 == 0 ? "Cover" : filler + filler + passage + "." }
        for degrees in [90, 180, 270] {
            let turned = try SamplePDF.turned(data, by: degrees, crop: CGRect(x: 40, y: 300, width: 520, height: 500))
            let new = try #require(PDFDocument(data: turned))
            let now = try #require(relocate([try mark(passage, on: 0, of: old)], in: new, from: old).found.first)
            #expect(now.page == 1)
            #expect(covered(now, in: new) == passage, "\(degrees)")
        }
        // Text drawn up the page.
        let upwards = try #require(PDFDocument(data: SamplePDF.make(sideways: true) { _ in filler + passage + "." }))
        let now = try #require(relocate([try mark(passage, on: 0, of: old)], in: upwards, from: old).found.first)
        #expect(now.rects.allSatisfy { $0.h > $0.w })
    }

    @Test func twoOnTheSamePassage() throws {
        let old = try pdf([passage + ". " + filler])
        let new = try pdf(["Cover", passage + ". " + filler])
        let marks = [
            try mark(passage, on: 0, of: old, id: "one", colour: 1), try mark(passage, on: 0, of: old, id: "two", colour: 2),
            try mark("people in cities that have few", on: 0, of: old, id: "inside"),
        ]
        let (found, lost) = relocate(marks, in: new, from: old)
        #expect(lost.isEmpty)
        #expect(found.map(\.id) == ["one", "two", "inside"] && found.map(\.colour) == [1, 2, 3])
        #expect(found[0].rects == found[1].rects && found.allSatisfy { $0.page == 1 })
    }

    @Test func withoutTextThereIsNothingToLookFor() throws {
        let document = try pdf([passage])
        let area = Highlight(
            id: "area", part: "main", page: 0, rects: [Rect(x: 10, y: 10, w: 90, h: 90)], start: nil, length: nil, colour: 1, text: "",
            created: Date())
        var marks = area
        marks.id = "marks"
        marks.text = " \u{AD}\n"
        #expect(relocate([area, marks], in: document, from: document).lost == ["area", "marks"])
        #expect(relocate([], in: document).found.isEmpty)
        let scan = try #require(PDFDocument(data: SamplePDF.withoutText()))
        #expect(relocate([try mark(passage, on: 0, of: document)], in: scan, from: document).lost == ["a"])
    }

    /// Nothing is known of the surroundings of one that an earlier replacement lost. It comes back with
    /// the file it was made in, and not wherever its words are.
    @Test func oneThatWasLostComesBackOnlyToItsPlace() throws {
        let document = try pdf([passage + ". " + filler, filler])
        var was = try mark(passage, on: 0, of: document)
        was.notFound = true
        let other = try pdf([filler + "In Peru, too: \(passage).", filler])
        for before in [nil, other, document] {
            #expect(relocate([was], in: other, from: before).lost == ["a"])
            let now = try #require(relocate([was], in: document, from: before).found.first)
            #expect(now.page == 0 && now.notFound == nil)
        }
    }

    @Test func blanksBetweenNumbersCount() {
        #expect(SqueezedText("12 3").bytes != SqueezedText("1 23").bytes)
        #expect(SqueezedText("12 3").bytes == SqueezedText("12\n 3").bytes)
        let page = SqueezedText("a 12 3 b")
        #expect(page.places(of: SqueezedText("3 b").bytes).map(page.range) == [5..<8])
        #expect(SqueezedText("table 1 a").bytes == Array("table1a".utf8))
    }

    /// The same highlight must come out of the same file, and typesetting must not matter.
    @Test func everythingIsFoundInTheSameFile() throws {
        let pages = (0..<4).map { page in (0..<30).map { "Sentence \($0) of page \(page) tells how towns grow. " }.joined() }
        let document = try pdf(pages, columns: 2)
        let marks = try (0..<4).flatMap { page in
            try [3, 17, 28].map { try mark("Sentence \($0) of page \(page) tells how towns", on: page, of: document, id: "\(page) \($0)") }
        }
        for before in [nil, document] {
            let (found, lost) = relocate(marks, in: document, from: before)
            #expect(lost.isEmpty)
            #expect(found == marks)
        }
    }

    @Test @MainActor func itWorksAsideWithFiles() async throws {
        let folder = try TemporaryFolder()
        let (old, new) = (folder.file("old.pdf"), folder.file("new.pdf"))
        try SamplePDF.make { _ in passage + "." }.write(to: old)
        try SamplePDF.make(pages: 2) { $0 == 0 ? "Cover" : passage + "." }.write(to: new)
        let was = try mark(passage, on: 0, of: try #require(PDFDocument(url: old)))
        #expect(try await relocate([was], in: new, from: old).found.map(\.page) == [1])
        // The old file may be gone, or nobody can read it any more. Then it is often the same one again.
        #expect(try await relocate([was], in: old, from: folder.file("none.pdf")).found == [was])
        await #expect(throws: PDFProblem.missing) { try await relocate([was], in: folder.file("none.pdf"), from: old) }
        try SamplePDF.locked(password: "x").write(to: new)
        await #expect(throws: PDFProblem.locked) { try await relocate([was], in: new, from: old) }
    }

    /// 300 highlights on 340 full pages.
    @Test(.timed) func aLongDocumentTakesSeconds() throws {
        func page(_ number: Int) -> String {
            (0..<48).map { "Row \($0) on sheet \(number) tells how towns number \(number * 7 + $0) grow along slow rivers. " }.joined()
        }
        let old = try pdf((0..<340).map(page))
        let new = try pdf(["Cover"] + (0..<340).map(page))
        let marks = try (0..<300).map { number in
            try mark("Row \(number % 40) on sheet \(number) tells how towns number", on: number, of: old, id: "\(number)")
        }
        var result = (found: [Highlight](), lost: [String]())
        let time = ContinuousClock().measure { result = relocate(marks, in: new, from: old) }
        print("300 highlights in 341 pages: \(time)")
        #expect(result.lost.isEmpty)
        #expect(result.found.map(\.page) == (1...300).map(\.self))
        #expect(time < .seconds(30))
    }
}

@Test func wordsFromAnotherProgramGetTheirPlace() async throws {
    let words = "Heat kills"
    let document = try pdf(["\(words) here. \(filler)\(filler)\(filler)\(filler)\(words) there."])
    let file = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString).pdf")
    defer { try? FileManager.default.removeItem(at: file) }
    try #require(document.dataRepresentation()).write(to: file)
    let first = try mark(words, on: 0, of: document, id: "a"), second = try mark(words, on: 0, of: document, turn: 1, id: "b")
    func foreign(_ highlight: Highlight) -> Highlight {
        var other = highlight
        (other.start, other.length) = (nil, nil)
        // Another program draws them a little higher and wider.
        other.rects = highlight.rects.map { Rect(x: $0.x - 1, y: $0.y - 1, w: $0.w + 2, h: $0.h + 3) }
        return other
    }
    var elsewhere = foreign(first), area = foreign(first), late = foreign(first)
    elsewhere.text = "Not on the page"
    area.text = ""
    late.page = 7
    #expect(
        try await placeInText([foreign(second), foreign(first), elsewhere, area, late], of: file) == [second, first, elsewhere, area, late])
}
