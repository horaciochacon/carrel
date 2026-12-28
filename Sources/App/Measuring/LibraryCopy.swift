import Foundation
import Library

/// What `--measure` and `--snapshot` work on: a copy of the library in a temporary folder, so that nothing it does
/// can reach the user's own files.
///
/// Links are followed all the way, and only what they lead to is copied. A copied link would lead
/// back to the user's file, and saving follows links.
enum LibraryCopy {
    private static let own = [PaperFiles.entry, PaperFiles.manifest, PaperFiles.highlights]

    /// Copies what the app reads: `library.bib`, and the references, notes, highlights and PDFs of
    /// each paper. On the same disk that takes no room, as the Mac copies a file only when it changes.
    /// - Parameter copy: a folder that is not there yet.
    static func make(of library: URL, at copy: URL) throws {
        let files = FileManager.default
        let source = library.resolvingSymlinksInPath()
        guard isFolder(source) else { throw Measure.Failure("There is no folder \(library.path).") }
        guard !(copy.resolvingSymlinksInPath().path + "/").hasPrefix(source.path + "/") else {
            throw Measure.Failure("The library holds the Mac's temporary folder, so it cannot be copied there.")
        }
        try files.createDirectory(at: copy, withIntermediateDirectories: true)
        for name in try files.contentsOfDirectory(atPath: source.path) where !name.hasPrefix(".") {
            let item = source.appending(path: name)
            let place = copy.appending(path: name)
            if name == "library.bib" {
                try copyFile(item, to: place)
            } else if own.contains(where: { files.fileExists(atPath: item.appending(path: $0).path) }) {
                try files.createDirectory(at: place, withIntermediateDirectories: false)
                for file in try files.contentsOfDirectory(atPath: item.resolvingSymlinksInPath().path) where !file.hasPrefix(".") {
                    guard
                        PaperFiles.originalTypes.union(["bib", "json", "md", "pdf"]).contains((file as NSString).pathExtension.lowercased())
                    else { continue }
                    try copyFile(item.appending(path: file), to: place.appending(path: file))
                }
            }
        }
    }

    /// Anything but a file is left out, as is a link that leads nowhere: the app cannot read those either.
    private static func copyFile(_ file: URL, to copy: URL) throws {
        let source = file.resolvingSymlinksInPath()
        var info = stat()
        guard stat(source.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
        // Neither takes the access rules along, which may deny deleting the copy. Only on one disk can the
        // Mac share what is in the file.
        guard
            clonefile(source.path, copy.path, 0) == 0
                || copyfile(source.path, copy.path, nil, copyfile_flags_t(COPYFILE_STAT | COPYFILE_XATTR | COPYFILE_DATA)) == 0
        else {
            throw Measure.Failure("\(file.path) could not be copied. \(String(cString: strerror(errno)))")
        }
        // A locked file would stay locked, and the copy has to be written and deleted.
        guard chflags(copy.path, 0) == 0, chmod(copy.path, info.st_mode & 0o777 | 0o600) == 0 else {
            throw Measure.Failure("The copy of \(file.path) cannot be written.")
        }
    }

    /// Any link is one too many, as `make` leaves none.
    /// - Throws: when anything in the folder may lead out of it, before the app opens it.
    static func check(_ copy: URL) throws {
        guard let path = strdup(copy.path) else { throw Measure.Failure("There is no memory left.") }
        defer { free(path) }
        var paths: [UnsafeMutablePointer<CChar>?] = [path, nil]
        // Physical: links are named and not followed.
        guard let all = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            throw Measure.Failure("The copy of the library is not there.")
        }
        defer { fts_close(all) }
        errno = 0
        while let item = fts_read(all) {
            let name = String(cString: item.pointee.fts_path)
            switch Int32(item.pointee.fts_info) {
            case FTS_D, FTS_DP, FTS_F: break
            case FTS_ERR, FTS_DNR, FTS_NS:
                throw Measure.Failure(
                    "\(name) cannot be checked, so nothing was opened. \(String(cString: strerror(item.pointee.fts_errno)))")
            default: throw Measure.Failure("\(name) may lead out of the copy of the library, so nothing was opened.")
            }
            errno = 0
        }
        guard errno == 0 else { throw Measure.Failure("The copy of the library could not be checked.") }
    }

    private static func isFolder(_ url: URL) -> Bool {
        (try? URL(filePath: url.resolvingSymlinksInPath().path).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}
