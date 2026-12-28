import CoreGraphics
import Foundation
import Observation

/// How many pages each PDF has. The strip looks for itself, so that it needs nothing from
/// whatever shows the pages.
@MainActor @Observable final class PageCounts {
    private var counts: [URL: Int] = [:]

    /// - Returns: nil while it is not known, or when the file cannot be read.
    func count(of file: URL) -> Int? { counts[file] }

    /// Every time, since the file may have been replaced by a longer one.
    func look(at file: URL) async {
        let count = await Self.pages(of: file)
        if counts[file] != count { counts[file] = count }
    }

    @concurrent nonisolated private static func pages(of file: URL) async -> Int? {
        guard let document = CGPDFDocument(file as CFURL), document.isUnlocked else { return nil }
        return document.numberOfPages
    }
}
