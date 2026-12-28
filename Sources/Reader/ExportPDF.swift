import Foundation
import Library
import PDFKit

/// Why there is no copy, in words for the user.
enum ExportProblem: LocalizedError, Equatable {
    case isOriginal, inLibrary, inZotero, notMade, notWritten(String)

    var errorDescription: String? {
        switch self {
        case .isOriginal: "This is the PDF itself, which Carrel never changes. Give the copy another name or place."
        case .inLibrary: "That file belongs to your library, and Carrel does not replace it. Give the copy another name or place."
        case .inZotero: "Carrel never writes to the Zotero folder. Choose another place."
        case .notMade: "The Mac could not make a copy of this PDF."
        case .notWritten(let why): why
        }
    }

    /// Places that the user may choose by mistake.
    static func with(_ file: URL, library: URL, zotero: URL = Zotero.folder) -> ExportProblem? {
        if Zotero.holds(file, zotero: zotero) { return .inZotero }
        return file.isInside(library) && FileManager.default.fileExists(atPath: file.path) ? .inLibrary : nil
    }
}

/// Writes a copy with the highlights as annotations that other programs show, and the thoughts as
/// their notes. The document stays as it is, and so does whatever was at the place if this fails.
///
/// It takes a moment, so it is not for the interface thread. The copy is made from the document's file:
/// annotations that are only in memory, such as the highlights the reader shows, do not go along. A
/// document without a file gives all that is on its pages.
///
/// - Parameters:
///   - highlights: of this PDF. Those with no place in it are left out.
///   - thoughts: by the id of their highlight.
func exportCopy(of document: PDFDocument, highlights: [Highlight], thoughts: [String: String], to file: URL) throws {
    // The file itself, since swapping in at a link would cut the link.
    let target = file.resolvingSymlinksInPath()
    if let original = document.documentURL, isSameFile(original, target) { throw ExportProblem.isOriginal }
    guard let copy = untouchedCopy(of: document) else { throw ExportProblem.notMade }
    for highlight in highlights where highlight.hasPlace(in: copy) {
        guard let page = copy.page(at: highlight.page),
            let annotation = HighlightLayer.annotation(for: highlight, turn: page.rotation, opacity: 1)
        else { continue }
        // PDFKit would put in the full name of the Mac's user, who may be sending this to others.
        annotation.userName = ""
        annotation.contents = thoughts[highlight.id]
        annotation.modificationDate = highlight.created
        annotation.shouldPrint = true
        page.addAnnotation(annotation)
    }
    guard let whole = copy.dataRepresentation() else { throw ExportProblem.notMade }

    let new = target.deletingLastPathComponent().appending(path: ".carrel-\(UUID().uuidString).tmp")
    defer { try? FileManager.default.removeItem(at: new) }
    do {
        try whole.write(to: new, options: .withoutOverwriting)
    } catch {
        let folder = target.deletingLastPathComponent().lastPathComponent
        throw ExportProblem.notWritten("Nothing can be written in the folder “\(folder)”. It may be locked, full or gone.")
    }
    guard rename(new.path, target.path) == 0 else {
        throw ExportProblem.notWritten("“\(file.lastPathComponent)” cannot be replaced.")
    }
}

/// From the bytes of its file if it has one, so without what was added in memory: PDFKit takes long to
/// write a large document, and changes some of its text each time.
private func untouchedCopy(of document: PDFDocument) -> PDFDocument? {
    if let file = document.documentURL, let data = try? Data(contentsOf: file), let copy = PDFDocument(data: data), !copy.isLocked {
        return copy
    }
    return document.dataRepresentation().flatMap(PDFDocument.init(data:))
}

private func isSameFile(_ one: URL, _ other: URL) -> Bool {
    func id(_ file: URL) -> NSObject? {
        (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject
    }
    guard let first = id(one), let second = id(other) else { return false }
    return first.isEqual(second)
}

extension Highlight {
    func hasPlace(in document: PDFDocument) -> Bool {
        notFound != true && (0..<document.pageCount).contains(page) && rects.contains { $0.frame.isUsable }
    }
}
