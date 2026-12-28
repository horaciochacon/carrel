import Foundation
import Library

public enum ZoteroProblem: LocalizedError, Equatable {
    case notThere(String)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .notThere(let folder):
            "There is no Zotero library in “\(folder)”. If yours is elsewhere, choose Settings… and set the Zotero folder."
        case .unreadable(let why): "Zotero's library could not be read: \(why). Try again, or see whether there is a newer Carrel."
        }
    }
}

public struct ZoteroCollection: Sendable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    /// Those it stands in, the outermost first.
    public let path: [String]
    /// The group library that it belongs to; nil for the user's own.
    public let group: String?
}

/// Everything in Zotero, as it was at one moment. Zotero's own files are only read: the database is
/// copied, and the copy is gone once it has been read.
public struct ZoteroLibrary: Sendable {
    /// The one added last comes first.
    public let papers: [ZoteroPaper]
    /// In the order of Zotero's own list.
    public let collections: [ZoteroCollection]

    /// - Parameter temporary: where the copy is made.
    @concurrent public static func read(
        from folder: URL, copyingTo temporary: URL = FileManager.default.temporaryDirectory
    ) async throws(ZoteroProblem) -> ZoteroLibrary {
        guard FileManager.default.fileExists(atPath: folder.appending(path: database).path) else {
            throw .notThere((folder.path as NSString).abbreviatingWithTildeInPath)
        }
        let place = temporary.appending(path: "carrel-zotero-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: place) }
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return try read(copy: copy(from: folder, to: place), folder: folder)
        } catch let failure as SQLiteFile.Failure {
            throw .unreadable(failure.words)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
    }

    // MARK: The copy

    private static let database = Zotero.database
    /// What Zotero has written and not yet put into the database itself.
    private static let companions = ["-wal", "-journal"]

    private struct Stamp: Equatable {
        let size: Int?, changed: Date?
        init(_ file: URL) {
            // A new address each time, as one remembers what it was told.
            let values = try? URL(filePath: file.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            (size, changed) = (values?.fileSize, values?.contentModificationDate)
        }
    }

    /// Zotero may be writing at this moment, and then the copies would not belong together.
    private static func copy(from folder: URL, to place: URL) throws -> URL {
        let names = [database] + companions.map { database + $0 }
        for turn in 0..<5 {
            let own = place.appending(path: "\(turn)")
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: false)
            let before = names.map { Stamp(folder.appending(path: $0)) }
            // One that is gone again by now shows below too.
            for (name, stamp) in zip(names, before) where stamp.size != nil {
                do { try FileManager.default.copyItem(at: folder.appending(path: name), to: own.appending(path: name)) } catch {
                    if FileManager.default.fileExists(atPath: folder.appending(path: name).path) { throw error }
                }
            }
            if names.map({ Stamp(folder.appending(path: $0)) }) == before { return own.appending(path: database) }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw ZoteroProblem.unreadable("Zotero is busy writing it")
    }

    // MARK: Reading

    private static func read(copy: URL, folder: URL) throws -> ZoteroLibrary {
        let file = try SQLiteFile(copy)
        var groups: [Int: String] = [:]
        try file.read("SELECT libraryID, name FROM groups") { row in row.number(0).map { groups[$0] = row.text(1) } }
        let collections = try collections(in: file, groups: groups)
        return ZoteroLibrary(papers: try papers(in: file, folder: folder), collections: collections)
    }

    private static func collections(in file: SQLiteFile, groups: [Int: String]) throws(SQLiteFile.Failure) -> [ZoteroCollection] {
        struct Found { let id: Int, name: String, library: Int }
        // Those in the bin, in the versions that keep them.
        let bin = try file.hasTable("deletedCollections") ? "WHERE collectionID NOT IN (SELECT collectionID FROM deletedCollections)" : ""
        var inside: [Int?: [Found]] = [:]
        try file.read("SELECT collectionID, collectionName, parentCollectionID, libraryID FROM collections \(bin)") { row in
            inside[row.number(2), default: []].append(Found(id: row.number(0) ?? 0, name: row.text(1), library: row.number(3) ?? 0))
        }
        var all: [ZoteroCollection] = []
        func add(_ parent: Int?, path: [String]) {
            // Taken out, so that two that name each other as parents do no harm.
            let own = (inside.removeValue(forKey: parent) ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for collection in own {
                all.append(ZoteroCollection(id: collection.id, name: collection.name, path: path, group: groups[collection.library]))
                add(collection.id, path: path + [collection.name])
            }
        }
        add(nil, path: [])
        // The user's own before those of groups.
        return all.filter { $0.group == nil } + all.filter { $0.group != nil }
    }

    private static func papers(in file: SQLiteFile, folder: URL) throws(SQLiteFile.Failure) -> [ZoteroPaper] {
        var records: [Int: ZoteroRecord] = [:]
        try file.read(
            """
            SELECT itemID, typeName, items.key FROM items JOIN itemTypes USING (itemTypeID) JOIN libraries USING (libraryID)
            WHERE typeName NOT IN ('attachment', 'note', 'annotation') AND libraries.type IN ('user', 'group')
                AND itemID NOT IN (SELECT itemID FROM deletedItems)
            """
        ) { row in row.number(0).map { records[$0] = ZoteroRecord(key: row.text(2), type: row.text(1)) } }
        try file.read(
            """
            SELECT itemID, fieldName, value FROM itemData JOIN fieldsCombined USING (fieldID) JOIN itemDataValues USING (valueID)
            WHERE fieldName NOT IN ('abstractNote', 'accessDate', 'libraryCatalog', 'language', 'rights')
            """
        ) { row in row.number(0).map { records[$0]?.fields[row.text(1)] = row.text(2) } }
        try file.read(
            """
            SELECT itemID, creatorType, firstName, lastName, fieldMode FROM itemCreators JOIN creators USING (creatorID)
            JOIN creatorTypes USING (creatorTypeID) ORDER BY itemID, orderIndex
            """
        ) { row in
            let creator = ZoteroRecord.Creator(role: row.text(1), first: row.text(2), last: row.text(3), isOneName: row.number(4) == 1)
            row.number(0).map { records[$0]?.creators.append(creator) }
        }
        var places: [Int: Set<Int>] = [:]
        try file.read("SELECT itemID, collectionID FROM collectionItems") { row in
            if let item = row.number(0), let collection = row.number(1) { places[item, default: []].insert(collection) }
        }
        let pdfs = try pdfs(in: file, folder: folder)
        // By number, which goes up with each one that is added.
        return records.sorted { $0.key > $1.key }.map { id, record in
            ZoteroPaper(id: id, record: record, pdfs: pdfs[id] ?? [], collections: places[id] ?? [])
        }
    }

    /// By the paper they belong to, the oldest first.
    private static func pdfs(in file: SQLiteFile, folder: URL) throws(SQLiteFile.Failure) -> [Int: [ZoteroPDF]] {
        var marks: [Int: [ZoteroMark]] = [:]
        try file.read(
            """
            SELECT parentItemID, items.key, type, text, comment, color, position, dateAdded FROM itemAnnotations JOIN items USING (itemID)
            WHERE itemID NOT IN (SELECT itemID FROM deletedItems) ORDER BY parentItemID, sortIndex
            """
        ) { row in
            let mark = ZoteroMark(
                key: row.text(1), kind: row.number(2) ?? 0, text: row.text(3), comment: row.text(4), colour: row.text(5),
                position: row.text(6),
                added: row.text(7))
            row.number(0).map { marks[$0, default: []].append(mark) }
        }
        var pdfs: [Int: [ZoteroPDF]] = [:]
        try file.read(
            """
            SELECT parentItemID, itemID, items.key, path, contentType = 'application/pdf',
                (SELECT value FROM itemData JOIN fieldsCombined USING (fieldID) JOIN itemDataValues USING (valueID)
                 WHERE itemData.itemID = itemAttachments.itemID AND fieldName = 'title')
            FROM itemAttachments JOIN items USING (itemID)
            WHERE parentItemID IS NOT NULL AND itemID NOT IN (SELECT itemID FROM deletedItems)
                AND (contentType = 'application/pdf' OR itemID IN (SELECT parentItemID FROM itemAnnotations)) ORDER BY itemID
            """
        ) { row in
            guard let paper = row.number(0), let id = row.number(1) else { return }
            let path = row.text(3), file = row.number(4) == 1 ? place(of: path, key: row.text(2), in: folder) : nil
            pdfs[paper, default: []].append(ZoteroPDF(file: file, names: [row.text(5), path], marks: marks[id] ?? []))
        }
        return pdfs
    }

    /// - Returns: nil for a file that is not on this Mac.
    private static func place(of path: String, key: String, in folder: URL) -> URL? {
        let stored = "storage:"
        let file: URL
        if path.hasPrefix(stored) {
            file = folder.appending(path: "storage/\(key)").appending(path: String(path.dropFirst(stored.count)))
        } else if path.hasPrefix("/") {
            file = URL(filePath: path)
        } else {
            return nil
        }
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
