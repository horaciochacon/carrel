import Foundation
import PDFKit
import Support
import Testing

@testable import Reader

@Test func wordMotions() {
    let page = pageText("one two three")
    #expect(page.move(0, .wordForward, count: 1) == 4)
    #expect(page.move(0, .wordForward, count: 2) == 8)
    #expect(page.move(0, .wordEnd, count: 1) == 2)
    #expect(page.move(2, .wordEnd, count: 1) == 6)
    #expect(page.move(8, .wordBack, count: 1) == 4)
    #expect(page.move(6, .wordBack, count: 1) == 4)
    #expect(page.move(5, .wordForward, count: 0) == 5)
}

@Test func punctuationIsItsOwnWord() {
    let page = pageText("a (b), c")
    var stops = [0]
    for _ in 0..<5 { stops.append(page.move(stops[stops.count - 1], .wordForward, count: 1)) }
    #expect(stops == [0, 2, 3, 4, 7, 7])
    #expect(page.move(3, .wordEnd, count: 1) == 5)
    #expect(page.move(7, .wordBack, count: 1) == 4)
}

@Test func wordMotionsCrossLinesAndStopAtTheEnds() {
    let page = pageText("one two\nthree four\n")
    #expect(page.move(4, .wordForward, count: 1) == 8)
    #expect(page.move(6, .wordEnd, count: 1) == 12)
    #expect(page.move(8, .wordBack, count: 1) == 4)
    #expect(page.move(0, .wordForward, count: 99) == 17)
    #expect(page.move(0, .wordEnd, count: 99) == 17)
    #expect(page.move(17, .wordBack, count: 99) == 0)
    #expect(page.move(999, .wordBack, count: 1) == 14)
    #expect(page.move(-4, .wordForward, count: 1) == 4)
}

@Test func motionsNeverLandInsideACharacter() {
    let text = "x \u{1D465}\u{1D466} e\u{301}te\u{301}\ncafe\u{301}"
    let page = pageText(text)
    var starts: Set<Int> = []
    var place = 0
    for character in text {
        starts.insert(place)
        place += character.utf16.count
    }
    for motion in [Motion.wordForward, .wordBack, .wordEnd, .lineStart, .lineEnd, .paragraph, .up, .down] {
        for start in 0..<text.utf16.count {
            #expect(starts.contains(page.move(start, motion, count: 1)))
        }
    }
    #expect(page.move(0, .wordEnd, count: 1) == 4)
    // The whole last letter, mark and all, is the end of the line.
    #expect(page.move(14, .lineEnd, count: 1) == text.utf16.count - 2)
}

@Test func lineMotions() {
    let page = pageText("one two\nthree\nfour five")
    #expect(page.move(5, .lineStart, count: 1) == 0)
    #expect(page.move(5, .lineEnd, count: 1) == 6)
    #expect(page.move(5, .lineEnd, count: 2) == 12)
    #expect(page.move(9, .lineStart, count: 3) == 8)
    // On the line break itself.
    #expect(page.move(7, .lineStart, count: 1) == 0)
}

@Test func downAndUpKeepTheColumnAcrossAShortLine() {
    let page = pageText("one two three\nab\nfour five six")
    #expect(page.move(9, .down, count: 1) == 15)
    #expect(page.move(9, .down, count: 2) == 17 + 9)
    #expect(page.move(17 + 9, .up, count: 2) == 9)
    #expect(page.move(9, .down, count: 50) == 17 + 9)
    #expect(page.move(17, .up, count: 50) == 0)
}

@Test func downKeepsTheColumn() throws {
    try onFirstPage(SamplePDF.make(columns: 2) { _ in numberedColumns }) { page in
        let text = PageText(page: page)
        let start = try range(of: "L3 some words", in: text)
        let below = try range(of: "L4 some words", in: text)
        #expect(text.move(start.lowerBound, .down, count: 1) == below.lowerBound)
        #expect(below.contains(text.move(start.lowerBound + 6, .down, count: 1)))
        #expect(text.move(below.lowerBound, .up, count: 1) == start.lowerBound)
        #expect(
            try range(of: "R8 other words", in: text).contains(
                text.move(try offset(of: "R3 other", in: text), .down, count: 5)))
    }
}

/// The string has the right column first, and its rows are a little higher than those on the left.
@Test func downDoesNotNeedTheStringInReadingOrder() {
    let right = typed("r1 xx\nr2 xx\nr3 xx", x: 300, top: 703)
    let left = typed("l1 xx\nl2 xx\nl3 xx", x: 100, top: 700)
    let page = PageText(string: right.string + "\n" + left.string, bounds: right.bounds + [.zero] + left.bounds)
    #expect(page.move(18, .down, count: 1) == 24)
    #expect(page.move(30, .up, count: 2) == 18)
    #expect(page.move(0, .down, count: 2) == 12)
}

@Test func downFromTheFootOfAColumnGoesToTheNext() {
    let left = typed("l1 xx\nl2 xx", x: 100), right = typed("r1 xx\nr2 xx", x: 300)
    let page = PageText(string: left.string + "\n" + right.string, bounds: left.bounds + [.zero] + right.bounds)
    #expect(page.move(6, .down, count: 1) == 12)
    #expect(page.move(12, .up, count: 1) == 6)
    #expect(page.move(18, .down, count: 1) == 18)
}

/// The string goes on from the foot of the left column at the top of the right one, and the other way round.
@Test func anEndlessCountEnds() {
    let left = typed("a1\na2", x: 100), right = typed("b1\nb2", x: 300), foot = typed("c1", x: 100, top: 600)
    let page = PageText(
        string: [left.string, right.string, foot.string].joined(separator: "\n"),
        bounds: left.bounds + [.zero] + right.bounds + [.zero] + foot.bounds)
    #expect(page.move(0, .down, count: .max) == 12)
    #expect(page.move(12, .up, count: .max) == 0)
}

@Test func downLeavesAHeadingWithNothingUnderIt() {
    // A page number in the corner, right of all the text below it.
    let corner = typed("12", x: 500, top: 760), body = typed("one two\nthree", x: 100)
    let page = PageText(string: corner.string + "\n" + body.string, bounds: corner.bounds + [.zero] + body.bounds)
    #expect(page.move(0, .down, count: 1) == 3)
    #expect(page.move(3, .up, count: 1) == 0)
}

@Test func downFollowsTurnedText() throws {
    let plain = try SamplePDF.make(sideways: true) { _ in "Alpha beta gamma\nsecond line here\nthird" }
    try onFirstPage(SamplePDF.turned(plain, by: 90)) { page in
        let text = PageText(page: page)
        let second = try offset(of: "second", in: text)
        #expect(text.move(0, .down, count: 1) == second)
        #expect(text.move(second, .lineEnd, count: 1) == (try range(of: "here", in: text).upperBound - 1))
    }
}

@Test func paragraphsAreJudgedByTheGaps() {
    let page = pageText("aa aa\nbb bb\ncc cc\ndd dd\nee ee", lineTops: [700, 688, 668, 656, 636])
    #expect(page.move(1, .paragraph, count: 1) == 12)
    #expect(page.move(1, .paragraph, count: 2) == 24)
    #expect(page.move(13, .paragraph, count: 1) == 24)
    // No paragraph left: the end of the page, as in Vim.
    #expect(page.move(13, .paragraph, count: 9) == 28)
    let even = pageText("aa aa\nbb bb\ncc cc")
    #expect(even.move(1, .paragraph, count: 1) == 16)
}

@Test func theTopOfAColumnIsNotAParagraph() {
    let left = typed("title\nl1 xx\nl2 xx", x: 100, lineTops: [740, 700, 688])
    let right = typed("r1 xx\nr2 xx\nr3 xx", x: 300, lineTops: [700, 688, 660])
    let page = PageText(string: left.string + "\n" + right.string, bounds: left.bounds + [.zero] + right.bounds)
    #expect(page.move(0, .paragraph, count: 1) == 6)
    #expect(page.move(6, .paragraph, count: 1) == 30)
}

@Test func nothingGoesBackwardsFromTheBlanksAtTheEnds() {
    let page = pageText("  one two\nthree  \n")
    let last = 17
    #expect(page.move(last, .wordForward, count: 1) == last)
    #expect(page.move(last, .wordEnd, count: 2) == last)
    #expect(page.move(last, .paragraph, count: 1) == last)
    #expect(page.move(0, .wordBack, count: 1) == 0)
    // The blanks after a line belong to it and show nothing, so its end is its last letter.
    #expect(page.move(16, .lineEnd, count: 1) == 14)
    #expect(page.move(9, .lineEnd, count: 1) == 8)
}

/// Lines 12 apart, each as far to the right of the column's edge as it begins with blanks.
private func starts(_ lines: [String]) -> [Int] {
    let text = lines.joined(separator: "\n")
    let page = pageText(text)
    var found: [Int] = []
    var place = 0
    let end = page.lines[page.lines.count - 1].upperBound - 1
    while true {
        place = page.move(place, .paragraph, count: 1)
        if place == end { break }
        found.append(page.lines.firstIndex { $0.lowerBound == place } ?? -1)
    }
    return found
}

@Test func anIndentStartsAParagraph() {
    #expect(
        starts([
            "the end of an earlier paragraph",
            "is here.",
            "  Another one begins with a line",
            "that goes on for a while and then",
            "stops.",
            "  A third begins and it goes on",
            "to the last line of the page.",
        ]) == [2, 5])
}

@Test func otherIndentsAreNotParagraphs() {
    // A heading in the middle, and a formula.
    #expect(
        starts([
            "the text goes on over the whole line",
            "            A heading",
            "and the text goes on after it here",
            "          x = y + z",
            "where x is the first of the letters",
            "and nothing else is new in this line",
        ]) == [])
    // A list, with its later lines under the first and at the edge.
    #expect(
        starts([
            "the text goes on over the whole line",
            "  \u{2022} one thing that takes a whole line",
            "  \u{2022} another thing that takes a line",
            "and the text goes on after it here",
            "  1. a numbered thing of a whole line",
            "and the text goes on after it here",
            "to the end of the page and no more",
        ]) == [])
    // A sentence that goes on after a formula.
    #expect(
        starts([
            "the text goes on over the whole line",
            "  where x is the first of the letters",
            "and nothing else is new in this line",
            "to the end of the page and no more",
        ]) == [])
    // References hang the other way.
    #expect(
        starts([
            "First author, a title of some length",
            "  and a journal in the second line of",
            "  it.",
            "Second author, a title of some length",
            "  and a journal in the second line.",
        ]) == [])
}

@Test func anIndentCountsFromItsOwnColumn() {
    let left = typed("the text of the left one\ngoes on to the end of it\nand stops at the foot now", x: 100)
    let right = typed("  It starts at the top\nwith an indent and goes on\nto the foot of this one", x: 300)
    let page = PageText(string: left.string + "\n" + right.string, bounds: left.bounds + [.zero] + right.bounds)
    #expect(page.move(0, .paragraph, count: 1) == left.string.utf16.count + 3)
}

// MARK: One press after another

@Test func pressesKeepTheColumnAcrossAShortLine() {
    let page = pageText("one two three\nab\nfour five six\nseven eight nine")
    var column: CGFloat?
    var place = page.move(9, .down, count: 1, column: &column)
    #expect(place == 15)
    place = page.move(place, .down, count: 1, column: &column)
    #expect(place == 17 + 9)
    place = page.move(place, .up, count: 2, column: &column)
    #expect(place == 9)
    // At the top, nothing moves and the column stays.
    #expect(page.move(place, .up, count: 1, column: &column) == 9)
    #expect(column != nil)

    place = page.move(9, .down, count: 1, column: &column)
    #expect(page.move(place, .lineEnd, count: 1, column: &column) == 15)
    #expect(column == nil)
    #expect(page.move(15, .down, count: 1, column: &column) == 17 + 1)
    for motion in [Motion.wordForward, .wordBack, .wordEnd, .lineStart, .paragraph] {
        column = 500
        _ = page.move(3, motion, count: 1, column: &column)
        #expect(column == nil)
    }
}

@Test func pressesReachTheEndOfAPageInOddOrder() {
    // Each line of the string is somewhere else on the page.
    var string: [String] = [], bounds: [CGRect] = []
    for number in 0..<60 {
        let piece = typed(
            String(repeating: "x", count: 3 + number * 7 % 30), x: CGFloat(number * 53 % 400), top: CGFloat(number * 97 % 700))
        if number > 0 { bounds.append(.zero) }
        string.append(piece.string)
        bounds += piece.bounds
    }
    let page = PageText(string: string.joined(separator: "\n"), bounds: bounds)
    #expect(page.lines.count >= 50)
    for motion in [Motion.down, .up] {
        for start in page.lines {
            var column: CGFloat?
            var place = start.lowerBound
            var seen: Set<Int> = []
            while true {
                let next = page.move(place, motion, count: 1, column: &column)
                if next == place { break }
                place = next
                let line = page.lines.firstIndex { $0.contains(place) } ?? -1
                #expect(seen.insert(line).inserted)
                if seen.count > page.lines.count { break }
            }
        }
    }
}

@Test func downGoesFromTheMarginToTheText() {
    // A stamp running up the margin, then the page.
    let up = (0..<8).map { CGRect(x: 20, y: 300 + 6 * CGFloat($0), width: 10, height: 6) }
    let body = typed("one two\nthree", x: 100)
    let page = PageText(string: "sideways\n" + body.string, bounds: up + [.zero] + body.bounds)
    #expect(page.move(0, .down, count: 1) == 9)
    #expect(page.move(9, .down, count: 1) == 17)
    #expect(page.move(17, .down, count: 1) == 17)
}
