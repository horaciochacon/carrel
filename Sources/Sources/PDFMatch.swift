import Foundation
import Library

/// Whether a PDF that the user has downloaded is the paper they went for.
public enum PDFMatch: Sendable {
    case paper, supplement
    /// Nobody could tell from what is in it.
    case unsure
    /// It is still being written, or damaged.
    case unfinished

    @concurrent public static func of(_ file: URL, doi: String, title: String) async -> PDFMatch {
        guard let reading = OpenPapers.reading(file) else { return .unfinished }
        guard reading.hasText else { return .unsure }
        let found = OwnDOI.find(in: reading), doi = LibraryStore.bareDOI(doi)
        if let whole = found.supplementTo { return LibraryStore.bareDOI(whole) == doi ? .supplement : .unsure }
        if let own = found.doi { return LibraryStore.bareDOI(own) == doi ? .paper : .unsure }
        // Another paper may name this one anywhere, and with hardly a word there nobody could tell.
        let opening = String(reading.opening.prefix(1000))
        guard title.contains(where: \.isLetter), opening.count(where: \.isLetter) >= 40, TitleCheck.isPlausible(title, in: [opening])
        else { return .unsure }
        return switch found.kind {
        case .paper: .paper
        case .supplement: .supplement
        case .preprint, .aboutAnother: .unsure
        }
    }
}
