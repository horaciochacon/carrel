import Foundation
import SQLite3

/// A made-up Zotero folder: the tables that Carrel reads, as Zotero lays them out, and generated PDFs.
public final class SampleZotero {
    public struct Mark {
        var key: String, kind: Int, text: String, comment: String, colour: String, page: Int, rects: [[Double]]
        public init(
            _ key: String, kind: Int = 1, _ text: String = "", comment: String = "", colour: String = "#ffd400", page: Int = 0,
            rects: [[Double]] = [[60, 700, 300, 712]]
        ) {
            (self.key, self.kind, self.text, self.comment, self.colour, self.page, self.rects) = (
                key, kind, text, comment, colour, page, rects
            )
        }
    }

    public struct Failure: Error { let words: String }

    public let folder: URL
    private var handle: OpaquePointer?
    private var last = 0
    private var values = 0

    /// - Parameter folder: made if it is not there.
    public init(in folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        sqlite3_open(folder.appending(path: "zotero.sqlite").path, &handle)
        // As Zotero has it, so that what was written last is only in the file beside the database.
        try run("PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0;")
        try run(Self.tables)
        for (number, name) in Self.types.enumerated() { try run("INSERT INTO itemTypes VALUES (\(number + 1), '\(name)')") }
        for (number, name) in Self.fields.enumerated() { try run("INSERT INTO fieldsCombined VALUES (\(number + 1), '\(name)')") }
        for (number, name) in Self.roles.enumerated() { try run("INSERT INTO creatorTypes VALUES (\(number + 1), '\(name)')") }
        try run("INSERT INTO libraries VALUES (1, 'user'), (2, 'group'), (3, 'feed'); INSERT INTO groups VALUES (77, 2, 'Lab');")
    }

    deinit { sqlite3_close(handle) }

    private static let types = [
        "journalArticle", "book", "bookSection", "report", "webpage", "thesis", "preprint", "attachment", "note", "annotation",
    ]
    private static let fields = [
        "title", "publicationTitle", "date", "DOI", "volume", "issue", "pages", "publisher", "place", "ISBN", "url", "extra", "bookTitle",
        "journalAbbreviation", "institution", "university", "thesisType", "edition", "reportNumber", "abstractNote",
    ]
    private static let roles = ["author", "editor", "translator"]

    private static let tables = """
        CREATE TABLE libraries (libraryID INTEGER PRIMARY KEY, type TEXT);
        CREATE TABLE groups (groupID INTEGER PRIMARY KEY, libraryID INT, name TEXT);
        CREATE TABLE itemTypes (itemTypeID INTEGER PRIMARY KEY, typeName TEXT);
        CREATE TABLE items (itemID INTEGER PRIMARY KEY, itemTypeID INT, dateAdded TEXT, libraryID INT, key TEXT);
        CREATE TABLE deletedItems (itemID INTEGER PRIMARY KEY);
        CREATE TABLE fieldsCombined (fieldID INT, fieldName TEXT);
        CREATE TABLE itemDataValues (valueID INTEGER PRIMARY KEY, value);
        CREATE TABLE itemData (itemID INT, fieldID INT, valueID INT);
        CREATE TABLE creatorTypes (creatorTypeID INTEGER PRIMARY KEY, creatorType TEXT);
        CREATE TABLE creators (creatorID INTEGER PRIMARY KEY, firstName TEXT, lastName TEXT, fieldMode INT);
        CREATE TABLE itemCreators (itemID INT, creatorID INT, creatorTypeID INT, orderIndex INT);
        CREATE TABLE collections (collectionID INTEGER PRIMARY KEY, collectionName TEXT, parentCollectionID INT, libraryID INT);
        CREATE TABLE collectionItems (collectionID INT, itemID INT);
        CREATE TABLE itemAttachments (itemID INTEGER PRIMARY KEY, parentItemID INT, linkMode INT, contentType TEXT, path TEXT);
        CREATE TABLE itemAnnotations (itemID INTEGER PRIMARY KEY, parentItemID INT, type INT, text TEXT, comment TEXT, color TEXT,
            sortIndex TEXT, position TEXT);
        """

    public func run(_ words: String) throws {
        guard sqlite3_exec(handle, words, nil, nil, nil) == SQLITE_OK else { throw Failure(words: String(cString: sqlite3_errmsg(handle))) }
    }

    private func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "''") + "'" }

    private func item(_ type: String, key: String, library: Int = 1) throws -> Int {
        last += 1
        let number = (Self.types.firstIndex(of: type) ?? 0) + 1
        try run("INSERT INTO items VALUES (\(last), \(number), '2024-03-05 06:07:08', \(library), \(quoted(key)))")
        return last
    }

    private func set(_ fields: KeyValuePairs<String, String>, of item: Int) throws {
        for (name, value) in fields {
            guard let field = Self.fields.firstIndex(of: name) else { throw Failure(words: "no field \(name)") }
            values += 1
            try run(
                "INSERT INTO itemDataValues VALUES (\(values), \(quoted(value))); INSERT INTO itemData VALUES (\(item), \(field + 1), \(values));"
            )
        }
    }

    /// - Parameter authors: "Black, Richard", or a name without a comma for an organisation.
    @discardableResult
    public func add(
        _ fields: KeyValuePairs<String, String>, as type: String = "journalArticle", authors: [String] = [], editors: [String] = [],
        library: Int = 1, collections: [Int] = []
    ) throws -> Int {
        let id = try item(type, key: "ITEM\(last + 1)", library: library)
        try set(fields, of: id)
        for (place, (name, role)) in (authors.map { ($0, 1) } + editors.map { ($0, 2) }).enumerated() {
            let parts = name.split(separator: ", ", maxSplits: 1).map(String.init), creator = id * 100 + place
            try run(
                "INSERT INTO creators VALUES (\(creator), \(quoted(parts.count > 1 ? parts[1] : "")), \(quoted(parts[0])), \(parts.count > 1 ? 0 : 1));"
                    + "INSERT INTO itemCreators VALUES (\(id), \(creator), \(role), \(place));")
        }
        for collection in collections { try run("INSERT INTO collectionItems VALUES (\(collection), \(id))") }
        return id
    }

    /// - Parameter data: nil for a file that Zotero knows of and that is not there.
    @discardableResult
    public func attach(
        _ data: Data?, named name: String, title: String = "Full Text PDF", type: String = "application/pdf", to paper: Int,
        marks: [Mark] = []
    ) throws -> Int {
        let key = "FILE\(last + 1)"
        let id = try item("attachment", key: key)
        try set(["title": title], of: id)
        try run("INSERT INTO itemAttachments VALUES (\(id), \(paper), 1, \(quoted(type)), \(quoted("storage:" + name)))")
        if let data {
            let place = folder.appending(path: "storage/\(key)")
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try data.write(to: place.appending(path: name))
        }
        try mark(marks, in: id)
        return id
    }

    public func mark(_ marks: [Mark], in file: Int) throws {
        for mark in marks {
            let id = try item("annotation", key: mark.key)
            let position =
                mark.kind == 4
                ? #"{"pageIndex":\#(mark.page),"width":2,"paths":[[1,2,3,4]]}"# : #"{"pageIndex":\#(mark.page),"rects":\#(mark.rects)}"#
            try run(
                "INSERT INTO itemAnnotations VALUES (\(id), \(file), \(mark.kind), \(quoted(mark.text)), \(quoted(mark.comment)), "
                    + "\(quoted(mark.colour)), '0000\(mark.page)|\(1000 + last)', \(quoted(position)))")
        }
    }

    public func collect(_ id: Int, _ name: String, in parent: Int? = nil, library: Int = 1) throws {
        try run("INSERT INTO collections VALUES (\(id), \(quoted(name)), \(parent.map(String.init) ?? "NULL"), \(library))")
    }

    public func bin(_ item: Int) throws { try run("INSERT INTO deletedItems VALUES (\(item))") }
}
