import CryptoKit
import Foundation

/// Reading and swapping in whole files. Contents are told apart by their bytes: `String` takes
/// an accent and its decomposed form for the same.
enum SafeFile {
    typealias Digest = SHA256.Digest

    /// The file is no longer the one that was read, so the change must be made again.
    struct ChangedMeanwhile: Error {}

    static func digest(_ data: Data) -> Digest { SHA256.hash(data: data) }
    static let emptyDigest = digest(Data())

    /// - Returns: nil when there is no such file.
    static func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch {
            if [ENOENT, ENOTDIR].contains(posixCode(of: error)) { return nil }
            throw LibraryError.unreadable(file: url.lastPathComponent, why: "It cannot be opened.")
        }
    }

    /// Writes to a hidden file beside `url`, then swaps it in.
    /// - Parameter old: what the file held when it was read; nil when there was none. If it holds
    ///   anything else by now, it is left alone and `ChangedMeanwhile` is thrown.
    static func write(_ data: Data, to url: URL, replacing old: Digest?) throws {
        // Swapping in at a link would cut the link and leave the real file behind.
        let target = url.resolvingSymlinksInPath()
        if old != nil, access(target.path, W_OK) != 0, errno != ENOENT {
            throw LibraryError.notWritable(url.lastPathComponent)
        }
        let new = temporary(in: target.deletingLastPathComponent())
        defer { try? FileManager.default.removeItem(at: new) }
        try data.write(to: new, options: .withoutOverwriting)
        if old != nil { try keepAttributes(of: target, on: new) }
        let handle = try FileHandle(forWritingTo: new)
        try handle.synchronize()
        try handle.close()

        guard try read(target).map(digest) == old else { throw ChangedMeanwhile() }
        if old == nil {
            do { try move(new, to: target) } catch LibraryError.keyTaken { throw ChangedMeanwhile() }
        } else if rename(new.path, target.path) != 0 {
            throw LibraryError.notWritable(url.lastPathComponent)
        }
    }

    /// Moves a file or folder on the same disk, and never onto another one.
    static func move(_ old: URL, to new: URL) throws {
        // Changing capitals only, the disk may say that the new name is taken, by the file itself.
        let isSameName = old.path != new.path && old.path.lowercased() == new.path.lowercased()
        if isSameName {
            guard rename(old.path, new.path) == 0 else { throw LibraryError.notWritable(old.lastPathComponent) }
            return
        }
        if renamex_np(old.path, new.path, UInt32(RENAME_EXCL)) == 0 { return }
        var code = errno
        if code == ENOTSUP || code == EINVAL {
            // Not every disk can do both in one step.
            var info = stat()
            if lstat(new.path, &info) == 0 {
                code = EEXIST
            } else if rename(old.path, new.path) == 0 {
                return
            }
        }
        throw code == EEXIST
            ? LibraryError.keyTaken(new.lastPathComponent) : LibraryError.notWritable(old.lastPathComponent)
    }

    /// A name that the library, Obsidian and Finder all pass over.
    static func temporary(in folder: URL) -> URL {
        folder.appending(path: ".carrel-\(UUID().uuidString).tmp")
    }

    /// Copies a file the user gave into a folder of the library, under a temporary name.
    static func copy(_ file: URL, into folder: URL) throws -> URL {
        let source = file.resolvingSymlinksInPath()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder), !isFolder.boolValue else {
            throw LibraryError.notAFile(file.lastPathComponent)
        }
        let copy = temporary(in: folder)
        try FileManager.default.copyItem(at: source, to: copy)
        // A locked file stays locked when copied, and could not be moved into place.
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: copy.path)
        return copy
    }

    /// Finder tags, permissions and the date of birth belong to the user's file, not to one save.
    private static func keepAttributes(of old: URL, on new: URL) throws {
        let born = try? FileManager.default.attributesOfItem(atPath: old.path)[.creationDate]
        _ = copyfile(old.path, new.path, nil, copyfile_flags_t(COPYFILE_METADATA))
        // Editors watch this date to see that the file changed.
        var attributes: [FileAttributeKey: Any] = [.modificationDate: Date()]
        attributes[.creationDate] = born
        try FileManager.default.setAttributes(attributes, ofItemAtPath: new.path)
    }

    static func posixCode(of error: any Error) -> Int32? {
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        return underlying?.domain == NSPOSIXErrorDomain ? underlying.map { Int32($0.code) } : nil
    }
}
