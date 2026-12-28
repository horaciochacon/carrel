import Foundation
import PDFKit

/// Where the words looked for stand on one page.
struct PageMatches: Equatable, Sendable {
    /// Counted from 0.
    let page: Int
    /// In the page's string, as in `PageText`, from its start to its end. Never empty.
    let ranges: [Range<Int>]
}

/// Finds words in one PDF, a page at a time, and keeps the text it has read.
///
/// It has a document of its own, because PDFKit's objects must not be used from two threads.
actor PDFSearch {
    private let data: Data
    private var document: PDFDocument?
    private var pages: [FoldedText?] = []
    /// The words of the pages read so far, for `PageText.quote`.
    private(set) var words = DocumentWords()

    /// - Parameter data: the whole file. It becomes a document with the first query.
    init(data: Data) { self.data = data }

    /// Matches page by page from `page` to the end, then from the start. The work stops when the
    /// stream is let go or the task reading it is cancelled. Data that cannot be opened gives none.
    func matches(_ q: String, from page: Int) -> AsyncStream<PageMatches> {
        let query = FoldedText.query(q)
        return AsyncStream { continuation in
            guard !query.isEmpty else { return continuation.finish() }
            let work = Task {
                for number in order(from: page) {
                    // Lets a newer query in between two pages.
                    await Task.yield()
                    if Task.isCancelled { break }
                    let ranges = text(of: number).ranges(of: query)
                    if !ranges.isEmpty { continuation.yield(PageMatches(page: number, ranges: ranges)) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    /// The words after reading up to `count` more pages, in the order a search from `page` has.
    /// Queries get their turn between the pages. Cancelling the task ends it early.
    func readWords(from page: Int, atMost count: Int = .max) async -> DocumentWords {
        for number in order(from: page).filter({ pages[$0] == nil }).prefix(max(0, count)) {
            await Task.yield()
            if Task.isCancelled { break }
            _ = text(of: number)
        }
        return words
    }

    /// Opens the document if need be. Every page, starting at one of them.
    private func order(from page: Int) -> [Int] {
        open()
        let first = min(max(0, page), max(0, pages.count - 1))
        return Array(first..<pages.count) + Array(0..<first)
    }

    /// How many pages have been read so far.
    var pagesRead: Int { pages.count { $0 != nil } }

    private func open() {
        guard pages.isEmpty, let opened = PDFDocument(data: data), !opened.isLocked else { return }
        document = opened
        pages = Array(repeating: nil, count: opened.pageCount)
    }

    private func text(of number: Int) -> FoldedText {
        if let known = pages[number] { return known }
        let string = autoreleasepool { document?.page(at: number)?.string ?? "" }
        let text = FoldedText(string)
        pages[number] = text
        words.add(DocumentWords(string))
        // With every page read, the document only takes up memory.
        if !pages.contains(where: { $0 == nil }) { document = nil }
        return text
    }
}
