import Foundation

/// What a PDF says of itself, told apart from the paper that the user has named. It asks no registry.
public struct PDFLook: Equatable, Sendable {
    /// Why the PDF may not be that paper's main text, in words for the user.
    public let doubt: String?
    /// The DOI of the paper that it is a supplement to, if it gives it.
    public let supplementTo: String?

    /// - Parameter doi: the paper's, as `Registry.doi` gives it.
    @concurrent public static func at(_ file: URL, beside doi: String) async throws -> PDFLook {
        guard try PDFSource.isPDF(file) else { return PDFLook(doubt: nil, supplementTo: nil) }
        let reading: PDFReading
        do { reading = try PDFReading(file) } catch is PDFReading.Failure { return PDFLook(doubt: nil, supplementTo: nil) }
        let found = OwnDOI.find(in: reading)
        let doubt: String? =
            switch found.kind {
            case .supplement: "This PDF looks like a supplement, and would be filed as the main text."
            case .aboutAnother: "This PDF looks like a correction, a comment or a review of the paper, and would be filed as its main text."
            default: found.doi.flatMap { $0 == doi ? nil : "This PDF gives another DOI, \($0). It may be another paper's." }
            }
        return PDFLook(doubt: doubt, supplementTo: found.supplementTo)
    }
}
