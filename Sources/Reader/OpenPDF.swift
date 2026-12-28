import Foundation
import PDFKit

public enum PDFProblem: Error, Equatable { case locked, damaged, missing }

/// Opens a PDF or says why it cannot be. `damaged` is anything that is there and is not a readable
/// PDF: another kind of file, a folder, a file without permission to read.
func openPDF(_ url: URL) throws(PDFProblem) -> PDFDocument {
    try check(url)
    return try usable(PDFDocument(url: url))
}

/// The same as the file is now, whatever is written into it later. The document does not know its
/// file, so nothing can be saved into it.
func readPDF(_ url: URL) throws(PDFProblem) -> (document: PDFDocument, data: Data) {
    try check(url)
    guard let data = snapshot(of: url) ?? (try? Data(contentsOf: url)) else { throw .damaged }
    let document = try usable(PDFDocument(data: data))
    // Before the first page is made.
    document.delegate = PageMaker.shared
    return (document, data)
}

/// The bytes of a file without taking up memory for them: the Mac reads what is asked for, and may
/// let go of it again. They come from a clone that nobody else can write to, as a file that becomes
/// shorter could crash the app. The clone has no name any more, and takes room on the disk only once
/// the file itself changes.
/// - Returns: nil where there can be no clone, as on another disk.
func snapshot(of url: URL, in folder: URL = FileManager.default.temporaryDirectory) -> Data? {
    var about = stat()
    // What iCloud has not brought yet has to be fetched by reading it.
    guard stat(url.path, &about) == 0, about.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
    let clone = folder.appending(path: "carrel-\(UUID().uuidString).pdf")
    guard clonefile(url.path, clone.path, 0) == 0 else { return nil }
    defer {
        // The clone of a locked file is locked too.
        chflags(clone.path, 0)
        unlink(clone.path)
    }
    guard let data = try? Data(contentsOf: clone, options: .alwaysMapped) else { return nil }
    // Read here, or PDFKit would read all of it on the main thread, where it goes through every page.
    data.withUnsafeBytes { _ = madvise(UnsafeMutableRawPointer(mutating: $0.baseAddress), $0.count, MADV_WILLNEED) }
    return data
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
