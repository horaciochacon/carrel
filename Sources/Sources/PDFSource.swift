import Foundation
import Library

/// Adds a paper from a PDF, with the reference that belongs to the DOI printed in it.
public struct PDFSource: Source {
    public let id = "pdf"
    private let registry: Registry
    private let read: @Sendable (URL) throws -> PDFReading

    public init(registry: Registry = Registry()) { self.init(registry: registry) { try PDFReading($0) } }

    init(registry: Registry, read: @escaping @Sendable (URL) throws -> PDFReading) {
        self.registry = registry
        self.read = read
    }

    /// The draft always has the PDF. When there is no reference for it, `problem` says why, and
    /// `doi` is what was found, if anything. For a supplement that is `supplementTo` instead.
    /// - Returns: nil when the file is not a PDF.
    /// - Throws: `CancellationError`, or `LibraryError.notAFile` when there is no such file.
    @concurrent public func draft(from input: SourceInput, used: Set<String>) async throws -> Draft? {
        guard case .file(let file) = input, try Self.isPDF(file) else { return nil }
        var draft = Draft(pdf: file)
        do {
            let reading = try read(file)
            let found = OwnDOI.find(in: reading)
            draft.doi = found.doi
            draft.supplementTo = found.supplementTo
            guard let doi = found.doi else {
                draft.problem =
                    switch found.kind {
                    case .supplement: Self.supplement
                    case .aboutAnother: Self.aboutAnother
                    default: reading.hasText ? Self.noDOI : Self.noText
                    }
                return draft
            }
            try Task.checkCancellation()
            let reference = try await registry.reference(doi: doi, used: used)
            // The DOI may still be that of a work that the PDF only speaks of.
            if TitleCheck.isPlausible(reference.title, in: reading.pages.map(\.text)) {
                draft.reference = reference
            } else {
                draft.problem =
                    "The DOI found in this PDF belongs to “\(reference.title)”, and the PDF does not seem to have that title. "
                    + "Use the DOI if it is right, or type another or the details."
            }
        } catch PDFReading.Failure.locked {
            draft.problem = "This PDF needs a password, so it could not be searched for a DOI. Type the DOI or the details."
        } catch PDFReading.Failure.damaged {
            draft.problem = "This PDF cannot be opened. It may be damaged or not complete."
        } catch let error as RegistryError {
            if error == .cancelled { throw CancellationError() }
            draft.problem = error.errorDescription
        }
        return draft
    }

    private static let noDOI = "No DOI was found that is sure to be this paper's. Type the DOI or the details."
    private static let supplement =
        "This looks like a supplement and not a paper. Add it to the paper it belongs to, or type the details."
    private static let aboutAnother =
        "This looks like a correction, a comment or a review, and the DOI in it may be that of the other work. Type its own DOI or the details."
    private static let noText = "This PDF has no text to search for a DOI. It may be a scan. Type the DOI or the details."

    /// By what the file holds, since a download may have any name, or by its name if it is damaged.
    public static func isPDF(_ file: URL) throws -> Bool {
        let isNamed = file.pathExtension.lowercased() == "pdf"
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else {
            if isNamed { throw LibraryError.notAFile(file.lastPathComponent) }
            return false
        }
        if isNamed { return true }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 1024))??.range(of: Data("%PDF-".utf8)) != nil
    }
}
