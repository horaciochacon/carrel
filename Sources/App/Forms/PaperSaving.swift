import Foundation
import Kit
import Library
import Sources

/// Puts what the form has into the library.
@MainActor struct PaperSaving {
    let workspace: Workspace
    private static let mostKeys = 5

    /// - Parameter make: gives the reference with a key that is not among those, which are in use.
    /// - Returns: the key it has.
    func add(pdf: URL?, source: String, make: (Set<String>) -> Reference) async throws -> String {
        try await check(pdf)
        var taken: Set<String> = []
        // Another program's folder, or a paper that came since, may have the name.
        while taken.count < Self.mostKeys {
            do {
                return try await workspace.store.add(make(taken.union(workspace.catalogue.papers.map(\.id))), pdf: pdf, source: source).id
            } catch LibraryError.keyTaken(let key) {
                taken.insert(key)
            }
        }
        throw Refusal("The names \(taken.sorted().inWords) are all taken in the library folder. Another title gives another name.")
    }

    func addPDF(_ pdf: URL, label: String, original: URL? = nil, to key: String) async throws -> PDFPart {
        try await check(pdf)
        return try await workspace.store.addPDF(pdf, label: label, original: original, to: key)
    }

    /// Anything that is not a PDF would be found out only when it is opened.
    private func check(_ file: URL?) async throws {
        guard let file, try await !Self.isPDF(file) else { return }
        throw Refusal("“\(file.lastPathComponent)” is not a PDF.")
    }

    @concurrent nonisolated private static func isPDF(_ file: URL) async throws -> Bool { try PDFSource.isPDF(file) }
}
