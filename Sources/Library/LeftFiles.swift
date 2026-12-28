import Foundation

/// What the app itself left half written when it was stopped, or the Mac was.
enum LeftFiles {
    /// Long enough that no file is still being written, by another Carrel or by a sync tool.
    static let age: TimeInterval = 60 * 60

    /// Files, and folders of papers that were being added, with the name only the app gives.
    /// - Parameters:
    ///   - known: how many files the store has seen in each paper's folder.
    ///   - now: another moment in tests.
    ///   - names: lists a folder.
    static func find(
        in root: URL, known: [String: Int], now: Date = Date(),
        names: (URL) -> [String] = LeftFiles.names
    ) -> [URL] {
        let all = names(root)
        let path = root.path
        let folders =
            [(root, all)]
            + all.compactMap { name in
                if let known = known[name], holds(known, path + "/" + name) { return nil }
                guard CitationKey.canNameFolder(name) else { return nil }
                let folder = root.appending(path: name)
                return (folder, names(folder))
            }
        return folders.flatMap { folder, names in names.filter(isOwn).map { folder.appending(path: $0) } }.filter { file in
            var info = stat()
            // When it came to be as it is here, which no other program can set back.
            return lstat(file.path, &info) == 0 && now.timeIntervalSince1970 - Double(info.st_ctimespec.tv_sec) > age
        }
    }

    /// Whether a folder holds this many files and nothing else. Opening every folder of a large library
    /// takes most of a second of the processor, and asking for its links next to nothing.
    ///
    /// A Mac's disk counts a link for each thing in a folder, and two more. Where a disk counts
    /// otherwise, the numbers differ and the folder is opened.
    private static func holds(_ count: Int, _ folder: String) -> Bool {
        var info = stat()
        return stat(folder, &info) == 0 && Int(info.st_nlink) == count + 2
    }

    /// For a folder of 2,000 this is several times as quick as `FileManager`.
    private static func names(in folder: URL) -> [String] {
        guard let open = opendir(folder.path) else { return [] }
        defer { closedir(open) }
        var names: [String] = []
        while let entry = readdir(open) {
            // The Mac ends the name with a zero, and only what is before that is there to be read.
            let length = Int(entry.pointee.d_namlen) + 1
            names.append(
                withUnsafePointer(to: &entry.pointee.d_name) { name in
                    name.withMemoryRebound(to: CChar.self, capacity: length) { String(cString: $0) }
                })
        }
        return names
    }

    /// As `SafeFile.temporary` makes them.
    private static func isOwn(_ name: String) -> Bool {
        name.hasPrefix(".carrel-") && name.hasSuffix(".tmp") && UUID(uuidString: String(name.dropFirst(8).dropLast(4))) != nil
    }
}
