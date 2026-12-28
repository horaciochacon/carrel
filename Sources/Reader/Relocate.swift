import Foundation
import Library
import PDFKit

/// Finds the highlights of a PDF again in the file that takes its place, away from the interface:
/// this is the one to call from the app. Both files are only read, by documents of its own.
///
/// - Parameters:
///   - highlights: of this one PDF; those of the paper's other PDFs must not be among them.
///   - old: the file they were made in, while it is still there. Only the words around each passage
///     can tell that a place in the new file is the right one. If it cannot be read, a highlight is
///     found again only where it stands in the new file exactly as it did.
/// - Throws: why the new file cannot be opened. An old one that cannot be opened is no reason.
/// - Returns: as `relocate(_:in:from:)`.
@concurrent public func relocate(
    _ highlights: [Highlight], in new: URL, from old: URL? = nil
) async throws(PDFProblem) -> (found: [Highlight], lost: [String]) {
    relocate(highlights, in: try openPDF(new), from: old.flatMap { try? openPDF($0) })
}

/// Why a file cannot be opened, or nil if it can. Of the old one only this tells the user why
/// highlights are not found.
@concurrent public func problem(opening file: URL) async -> PDFProblem? {
    do throws(PDFProblem) { _ = try openPDF(file) } catch { return error }
    return nil
}

/// The same with documents that nobody else is using. It takes seconds in a long PDF, so never call it
/// on the interface thread.
///
/// A lost highlight keeps its words and its thought, while one at another country's number would mislead
/// without a sign. So whatever is not certain is lost.
///
/// - Returns: the highlights with their new places, in the order given, and the ids of those that are
///   not there, or that could be in several places. A drawn area has no words to look for and is lost.
func relocate(
    _ highlights: [Highlight], in new: PDFDocument, from old: PDFDocument? = nil
) -> (found: [Highlight], lost: [String]) {
    let places = Relocation(highlights, new: new, old: old).places()
    var found: [String: Highlight] = [:]
    // The text of a page with its rectangles takes a while, so each is read once.
    for (page, marks) in Dictionary(grouping: highlights.filter { places[$0.id] != nil }, by: { places[$0.id]?.page }) {
        guard let page else { continue }
        autoreleasepool {
            guard let text = new.page(at: page).map(PageText.init(page:)) else { return }
            for var mark in marks {
                guard let range = places[mark.id]?.range else { continue }
                let rects = text.rects(for: range)
                guard !rects.isEmpty else { continue }
                (mark.page, mark.rects, mark.start, mark.length, mark.notFound) = (page, rects, range.lowerBound, range.count, nil)
                found[mark.id] = mark
            }
        }
    }
    return (highlights.compactMap { found[$0.id] }, highlights.map(\.id).filter { found[$0] == nil })
}

/// Decides where each highlight belongs in the new file.
private struct Relocation {
    struct Place { let page: Int, range: Range<Int> }

    /// A place among the squeezed letters of one page.
    private struct Spot: Equatable { let page: Int, letters: Range<Int> }

    /// The letters next to a passage, on the pages before and after too. The nearest come first.
    private struct Surroundings: Equatable {
        /// This many letters on either side tell one place from another.
        static let near = 40
        var before: [UInt8] = [], after: [UInt8] = []

        init(of spot: Spot, on pages: [SqueezedText], reach: Int = near) {
            var page = spot.page
            before = pages[page].before(spot.letters, atMost: reach).reversed()
            while before.count < reach, page > 0 {
                page -= 1
                before += pages[page].bytes.suffix(reach - before.count).reversed()
            }
            page = spot.page
            after = Array(pages[page].after(spot.letters, atMost: reach))
            while after.count < reach, page < pages.count - 1 {
                page += 1
                after += pages[page].bytes.prefix(reach - after.count)
            }
        }

        /// How many letters are the same, counted from the passage to the first that differs.
        func agreement(with other: Surroundings) -> (before: Int, after: Int) {
            func same(_ one: [UInt8], _ other: [UInt8]) -> Int { zip(one, other).prefix { $0 == $1 }.count }
            return (same(before, other.before), same(after, other.after))
        }
        func total(with other: Surroundings) -> Int {
            let (before, after) = agreement(with: other)
            return before + after
        }
    }

    /// So many letters around a passage have to agree, or all there are in a shorter document.
    private static let enough = 30
    /// Some of them on both sides, unless the document or the sentence begins or ends there.
    private static let enoughOnOneSide = 6
    /// With a number in the passage, the rest of its sentence has to agree as well, up to this many
    /// letters away on either side. A sentence that differs only farther away is taken for the same.
    ///
    /// Without a number too many of the right places would be lost. This gives up some safety: "men had
    /// higher rates than women" can still move to another country's sentence when the country stands
    /// more than `near` letters away, and also nearer than that, from `enoughOnOneSide` letters on, if
    /// enough of the letters on the other side are the same.
    private static let sentenceReach = 80
    /// By how much a place has to fit better than any other one.
    private static let lead = 6
    /// Shorter words can stand at the same place of another file by chance.
    private static let shortestWithoutSurroundings = 12

    private let highlights: [Highlight]
    private let pages: [SqueezedText]
    private let oldPages: [SqueezedText]
    private let sentences: Sentences
    private let oldSentences: Sentences

    init(_ highlights: [Highlight], new: PDFDocument, old: PDFDocument?) {
        self.highlights = highlights
        func texts(_ document: PDFDocument?) -> [String] {
            guard let document, !highlights.isEmpty else { return [] }
            return (0..<document.pageCount).map { page in autoreleasepool { document.page(at: page)?.string ?? "" } }
        }
        let (newTexts, oldTexts) = (texts(new), texts(old))
        (pages, oldPages) = (newTexts.map(SqueezedText.init), oldTexts.map(SqueezedText.init))
        (sentences, oldSentences) = (Sentences(newTexts), Sentences(oldTexts))
    }

    func places() -> [String: Place] {
        // Several highlights often have the same words.
        var known: [[UInt8]: (new: [Spot], old: [Spot])] = [:]
        return highlights.reduce(into: [:]) { places, highlight in
            let words = SqueezedText(highlight.text)
            guard !words.bytes.isEmpty else { return }
            let spots = known[words.bytes] ?? (Self.spots(of: words.bytes, on: pages), Self.spots(of: words.bytes, on: oldPages))
            known[words.bytes] = spots
            let spot =
                if let origin = origin(of: highlight, among: spots.old) {
                    bySurroundings(origin, words: words, old: spots.old, new: spots.new)
                } else {
                    atSamePlace(highlight, words: words, among: spots.new)
                }
            places[highlight.id] = spot.map { Place(page: $0.page, range: pages[$0.page].range(of: $0.letters)) }
        }
    }

    private static func spots(of words: [UInt8], on pages: [SqueezedText]) -> [Spot] {
        pages.enumerated().flatMap { page, text in text.places(of: words).map { Spot(page: page, letters: $0) } }
    }

    /// Where it was in the old file. One that was lost before has a place in some earlier file.
    private func origin(of highlight: Highlight, among old: [Spot]) -> Spot? {
        guard highlight.notFound != true, let start = highlight.start, oldPages.indices.contains(highlight.page) else { return nil }
        let first = oldPages[highlight.page].byte(at: start)
        return old.filter { $0.page == highlight.page }.min { abs($0.letters.lowerBound - first) < abs($1.letters.lowerBound - first) }
    }

    /// Without surroundings, being there only once proves nothing: the right one may have been removed.
    private func atSamePlace(_ highlight: Highlight, words: SqueezedText, among new: [Spot]) -> Spot? {
        guard words.bytes.count >= Self.shortestWithoutSurroundings else { return nil }
        return new.first { spot in
            let range = pages[spot.page].range(of: spot.letters)
            return spot.page == highlight.page && range.lowerBound == highlight.start && range.count == highlight.length
                && isWhole(spot, endsSplit: words.endsSplit, origin: nil)
        }
    }

    private func bySurroundings(_ origin: Spot, words: SqueezedText, old: [Spot], new: [Spot]) -> Spot? {
        let around = Surroundings(of: origin, on: oldPages)
        let fitting = new.filter { isWhole($0, endsSplit: words.endsSplit, origin: origin) }
            .map { (spot: $0, around: Surroundings(of: $0, on: pages)) }
            .filter { isEnough(around, at: origin, $0.around, at: $0.spot, for: words.bytes) }
            .map { (spot: $0.spot, around: $0.around, score: around.total(with: $0.around)) }
        guard let best = fitting.max(by: { $0.score < $1.score }) else { return nil }

        // The words may belong to another place of the old file, and the right ones be gone. One whose
        // sentence is another cannot be meant, as among the new places.
        let others = old.filter { $0 != origin }.map { (spot: $0, around: Surroundings(of: $0, on: oldPages)) }
            .filter { other in
                other.around.total(with: best.around) + Self.lead > best.score
                    && (!Self.hasNumber(words.bytes) || comparedSentence(other.spot, best.spot).agrees)
            }
        let rivals = others.map { $0.around.total(with: best.around) } + fitting.filter { $0.spot != best.spot }.map(\.score)
        guard let rival = rivals.max(), best.score < rival + Self.lead else { return best.spot }

        // With the same surroundings everywhere, as in a form, the order tells if none is missing.
        let twins = fitting.filter { $0.around == around }.map(\.spot)
        let before = others.filter { $0.around == around }.map(\.spot)
        guard twins.count == before.count + 1 else { return nil }
        return twins[before.count { ($0.page, $0.letters.lowerBound) < (origin.page, origin.letters.lowerBound) }]
    }

    private func isEnough(_ old: Surroundings, at origin: Spot, _ new: Surroundings, at spot: Spot, for words: [UInt8]) -> Bool {
        let (before, after) = old.agreement(with: new)
        // Fewer than usual at the start and the end of a document.
        let (allBefore, allAfter) = (min(old.before.count, new.before.count), min(old.after.count, new.after.count))
        let all = allBefore + allAfter
        // Where hardly anything is around it, the passage has to be of some length itself.
        guard before + after >= min(Self.enough, all), words.count + before + after >= Self.enough else { return false }

        let sentence = comparedSentence(origin, spot)
        guard sentence.agrees || !Self.hasNumber(words) else { return false }
        // Where the passage ends with its sentence, the neighbour may have been written anew.
        return (sentence.before == 0 || before >= min(Self.enoughOnOneSide, allBefore))
            && (sentence.after == 0 || after >= min(Self.enoughOnOneSide, allAfter))
    }

    private static func hasNumber(_ words: [UInt8]) -> Bool { words.contains(where: \.isDigit) }

    /// Whether the rest of the sentence is the same at a place of the old file and one of the new, and
    /// how many letters it has. It often says which country or year the passage is about. The longer
    /// rest counts, since the new sentence may have got another beginning.
    private func comparedSentence(_ origin: Spot, _ spot: Spot) -> (agrees: Bool, before: Int, after: Int) {
        let old = Surroundings(of: origin, on: oldPages, reach: Self.sentenceReach)
        let new = Surroundings(of: spot, on: pages, reach: Self.sentenceReach)
        let (was, now) = (rest(at: origin, old, on: oldPages, oldSentences), rest(at: spot, new, on: pages, sentences))
        let (before, after) = (max(was.before, now.before), max(was.after, now.after))
        let same = old.agreement(with: new)
        let agrees =
            same.before >= min(before, old.before.count, new.before.count)
            && same.after >= min(after, old.after.count, new.after.count)
        return (agrees, before, after)
    }

    /// How many of the letters around a passage belong to its sentence. A mark at its end alone is none.
    private func rest(
        at spot: Spot, _ around: Surroundings, on pages: [SqueezedText], _ sentences: Sentences
    ) -> (before: Int, after: Int) {
        /// Where the next sentence begins, if one ends with this byte.
        func next(_ page: Int, _ byte: Int) -> Sentences.Start? {
            guard Sentences.marks.contains(pages[page].bytes[byte]) else { return nil }
            return sentences.next(after: pages[page].range(of: byte..<byte + 1).lowerBound, on: page)
        }
        func says(_ letters: ArraySlice<UInt8>) -> Bool { letters.contains { !Sentences.isSign($0) } }

        var before = around.before.count
        var (page, byte) = (spot.page, spot.letters.lowerBound)
        for number in 0..<before {
            while byte == 0 {
                page -= 1
                byte = pages[page].bytes.count
            }
            byte -= 1
            guard let start = next(page, byte) else { continue }
            // Between the two may be the number of a reference.
            if start.page == page {
                let first = pages[page].byte(at: start.offset)
                before = max(0, number - max(0, first - byte - 1))
            } else {
                before = number - min(number, pages[page].bytes.count - byte - 1)
            }
            break
        }

        var after = around.after.count
        let passage = pages[spot.page].range(of: spot.letters)
        let endsItself = spot.letters.suffix(8).contains { byte in
            next(spot.page, byte).map { $0.page > spot.page || $0.offset >= passage.upperBound } ?? false
        }
        if endsItself { after = 0 }
        (page, byte) = (spot.page, spot.letters.upperBound)
        for number in 0..<after {
            while byte == pages[page].bytes.count { (page, byte) = (page + 1, 0) }
            if next(page, byte) != nil {
                after = number + 1
                break
            }
            byte += 1
        }
        return (says(around.before.prefix(before)) ? before : 0, says(around.after.prefix(after)) ? after : 0)
    }

    /// Whether the passage does not begin or end inside a word or number, unless it did so before.
    private func isWhole(_ spot: Spot, endsSplit: Bool, origin: Spot?) -> Bool {
        let page = pages[spot.page]
        let (before, after) = (page.cutOff(before: spot.letters), page.cutOff(after: spot.letters))
        if !before.isEmpty, origin.map({ oldPages[$0.page].cutOff(before: $0.letters) }) != before { return false }
        return after.isEmpty || endsSplit || origin.map { oldPages[$0.page].cutOff(after: $0.letters) } == after
    }
}
