import Foundation
import PDFKit

public enum PDFProblem: Error, Equatable { case locked, damaged, missing }

/// Opens a PDF or says why it cannot be. `damaged` is anything that is there and is not a readable
/// PDF: another kind of file, a folder, a file without permission to read.
func openPDF(_ url: URL) throws(PDFProblem) -> PDFDocument {
    try check(url)
    return try usable(PDFDocument(url: url))
}

/// The same with the whole file in memory. Nobody has to read the disk again to show a page, and
/// the document does not know its file, so nothing can be saved into it.
func readPDF(_ url: URL) throws(PDFProblem) -> (document: PDFDocument, data: Data) {
    try check(url)
    guard let data = try? Data(contentsOf: url) else { throw .damaged }
    let document = try usable(PDFDocument(data: data))
    // Before the first page is made.
    document.delegate = PageMaker.shared
    return (document, data)
}

private func check(_ url: URL) throws(PDFProblem) {
    var isFolder: ObjCBool = false
    guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { throw .missing }
    // Reading a pipe or a device could wait for ever.
    let target = url.resolvingSymlinksInPath()
    guard !isFolder.boolValue, (try? target.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    else { throw .damaged }
}

private func usable(_ document: PDFDocument?) throws(PDFProblem) -> PDFDocument {
    guard let document else { throw .damaged }
    if document.isLocked { throw .locked }
    guard document.pageCount > 0 else { throw .damaged }
    return document
}
