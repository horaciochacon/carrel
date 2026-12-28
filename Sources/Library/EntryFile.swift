import Foundation

/// The user's `entry.bib`. The app writes it once; afterwards only its key ever changes.
struct EntryFile {
    let references: [Reference]
    private let data: Data
    private let keyRanges: [Range<Int>]

    init(_ data: Data) throws(PaperFiles.Unusable) {
        guard let text = String(validating: data, as: UTF8.self) else {
            throw PaperFiles.Unusable(why: "\(PaperFiles.entry) is not UTF-8 text.")
        }
        var scanner = BibScanner(text)
        do {
            references = try scanner.references()
        } catch {
            throw PaperFiles.Unusable(why: "\(PaperFiles.entry), line \(error.line): \(error.message)")
        }
        guard !references.isEmpty else { throw PaperFiles.Unusable(why: "\(PaperFiles.entry) holds no reference.") }
        self.data = data
        keyRanges = scanner.keyRanges
    }

    /// Which reference is the paper's. A file may hold others, such as the book a chapter is
    /// from, and then a guess could give the paper another one's name.
    /// - Parameters:
    ///   - folder: the name of the paper's folder.
    ///   - note: the key that the paper's note goes by.
    ///   - renamedTo: the key a rename under way is giving the paper.
    /// - Returns: nil when it is unclear.
    func own(folder: String, note: String?, renamedTo: String?) -> Int? {
        for key in [folder, note, renamedTo] {
            if let key, let place = references.firstIndex(where: { $0.key == key }) { return place }
        }
        return references.count == 1 ? 0 : nil
    }

    /// Every byte but those of the key stays.
    func renamed(_ own: Int, to new: String) throws -> Data {
        let others = references.enumerated().filter { $0.offset != own }.map(\.element.key)
        if others.contains(where: { $0.lowercased() == new.lowercased() }) { throw LibraryError.keyTaken(new) }
        let old = references[own].key
        if others.contains(old) {
            throw LibraryError.unreadable(file: PaperFiles.entry, why: "Two references in it have the key \(old).")
        }
        // The entry already has the new key when an earlier rename was cut short.
        if old == new { return data }
        let range = keyRanges[own]
        return data.prefix(range.lowerBound) + Data(new.utf8) + data.dropFirst(range.upperBound)
    }
}
