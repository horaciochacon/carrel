import Foundation
import Kit
import Library
import Reader
import Sources

/// Brings papers from Zotero into the library: their details, their PDFs and what the user marked in
/// them. A paper that is there already gets only what it lacks.
@MainActor struct ZoteroImport {
    struct Outcome {
        var key: String
        var isNew = false
        var pdfs = 0, highlights = 0
        // What stayed in Zotero: drawn by hand, or without a place in the PDF here, or without a PDF.
        var drawings = 0, unplaced = 0, homeless = 0
        /// Why not everything came.
        var problem: String?
    }

    private typealias Mark = (highlight: Highlight, comment: String?)

    let workspace: Workspace
    let bringsHighlights: Bool

    /// - Throws: if nothing came at all.
    func bring(_ paper: ZoteroPaper) async throws -> Outcome {
        let pdfs = await Self.usable(paper.pdfs)
        var outcome = try await place(paper, with: pdfs.first { $0.file != nil && !$0.pdf.isAppendix }?.file)
        do {
            guard let before = await workspace.store.paper(outcome.key) else { throw LibraryError.unknownPaper(outcome.key) }
            for (pdf, file) in pdfs {
                let known = Set(before.highlights.compactMap(\.zotero)), new = pdf.highlights(part: "", but: known, taken: []).count
                guard let file else {
                    if bringsHighlights { outcome.homeless += new }
                    continue
                }
                let isLacking = outcome.isNew || (pdf.isAppendix ? !before.hasAppendix : !before.hasMainText)
                try await bring(pdf, file, isLacking: isLacking, into: &outcome)
                if bringsHighlights, outcome.isNew || new > 0 { outcome.drawings += pdf.drawingCount }
            }
        } catch {
            outcome.problem = error.localizedDescription
        }
        return outcome
    }

    /// - Parameter isLacking: the paper had none of this kind.
    private func bring(_ pdf: ZoteroPDF, _ file: URL, isLacking: Bool, into outcome: inout Outcome) async throws {
        let key = outcome.key, now = try await paper(key)
        let known = Set(now.highlights.compactMap(\.zotero)), taken = Set(now.highlights.map(\.id)).union(now.thoughts.keys)
        func marks(in part: String) -> [Mark] { bringsHighlights ? pdf.highlights(part: part, but: known, taken: taken) : [] }

        let files = now.parts.map { (id: $0.id, file: workspace.store.url(of: $0, in: key)) }
        if let same = await Self.same(as: file, among: files) {
            if outcome.isNew, same == now.parts.first?.id, outcome.pdfs == 0 { outcome.pdfs = 1 }
            try await keep(await Self.placed(marks(in: same), in: file), into: &outcome)
        } else if isLacking || pdf.isAppendix && !marks(in: "").isEmpty {
            let label = now.freeLabel(pdf.isAppendix ? "Appendix" : "Main text")
            let part = try await PaperSaving(workspace: workspace).addPDF(file, label: label, to: key)
            outcome.pdfs += 1
            try await keep(await Self.placed(marks(in: part.id), in: file), into: &outcome)
        } else if let main = now.mainText, let own = files.first(where: { $0.id == main.id })?.file, !marks(in: main.id).isEmpty {
            // Another copy of the paper, such as one with the day it was downloaded on each page.
            let all = marks(in: main.id), moved = await Self.moved(Self.placed(all, in: file), from: file, to: own)
            outcome.unplaced += all.count - moved.count
            try await keep(moved, into: &outcome)
        }
    }

    private func paper(_ key: String) async throws -> Paper {
        guard let paper = await workspace.store.paper(key) else { throw LibraryError.unknownPaper(key) }
        return paper
    }

    /// Stores highlights and what the user wrote about them. A passage that is highlighted in Carrel
    /// already stays as it is there.
    private func keep(_ marks: [Mark], into outcome: inout Outcome) async throws {
        guard !marks.isEmpty else { return }
        let now = try await paper(outcome.key), was = now.highlights
        var all = was, comments: [(id: String, comment: String)] = []
        for (highlight, comment) in marks {
            var id = highlight.id
            if let same = all.firstIndex(where: { $0.isSamePassage(as: highlight) }) {
                id = all[same].id
                if all[same].zotero == nil { all[same].zotero = highlight.zotero }
            } else {
                all.append(highlight)
            }
            if let comment, now.thoughts[id] == nil { comments.append((id, comment)) }
        }
        try await workspace.store.setHighlights(all, was: was, in: outcome.key)
        for (place, (id, comment)) in comments.enumerated() {
            do { _ = try await workspace.store.setThought(comment, for: id, in: outcome.key, was: nil) } catch {
                // As if they had not come, so that they come whole the next time.
                let late = Set(comments[place...].map(\.id)), old = Dictionary(was.map { ($0.id, $0) }) { $1 }
                let rest = all.compactMap { late.contains($0.id) ? old[$0.id] : $0 }
                try? await workspace.store.setHighlights(rest, was: all, in: outcome.key)
                outcome.highlights += rest.count - was.count
                throw error
            }
        }
        outcome.highlights += all.count - was.count
    }

    /// Finds the paper in the library, or adds it.
    private func place(_ paper: ZoteroPaper, with pdf: URL?) async throws -> Outcome {
        if let key = Shelf(workspace.catalogue).key(of: paper) { return Outcome(key: key) }
        do {
            let key = try await PaperSaving(workspace: workspace).add(pdf: pdf, source: paper.source) { paper.reference(used: $0) }
            // The next one may be the same paper again.
            _ = await workspace.arrives { workspace.catalogue.paper(key) != nil }
            return Outcome(key: key, isNew: true)
        } catch LibraryError.alreadyHere(let key) {
            return Outcome(key: key)
        }
    }

    // MARK: Files

    @concurrent nonisolated private static func usable(_ pdfs: [ZoteroPDF]) async -> [(pdf: ZoteroPDF, file: URL?)] {
        pdfs.map { pdf in (pdf, pdf.file.flatMap { (try? PDFSource.isPDF($0)) == true ? $0 : nil }) }
    }

    @concurrent nonisolated private static func same(as file: URL, among parts: [(id: String, file: URL)]) async -> String? {
        parts.first { FileManager.default.contentsEqual(atPath: file.path, andPath: $0.file.path) }?.id
    }

    private static func placed(_ marks: [Mark], in file: URL) async -> [Mark] {
        guard !marks.isEmpty, let placed = try? await placeInText(marks.map(\.highlight), of: file) else { return marks }
        return zip(placed, marks).map { ($0, $1.comment) }
    }

    /// - Returns: without those that would have neither a place nor words.
    private static func moved(_ marks: [Mark], from old: URL, to new: URL) async -> [Mark] {
        let found = (try? await relocate(marks.map(\.highlight), in: new, from: old))?.found ?? []
        let places = Dictionary(found.map { ($0.id, $0) }) { $1 }
        return marks.compactMap { mark in
            if let place = places[mark.highlight.id] { return (place, mark.comment) }
            guard !mark.highlight.text.isEmpty || mark.comment != nil else { return nil }
            var lost = mark.highlight
            lost.notFound = true
            return (lost, mark.comment)
        }
    }
}

extension Highlight {
    fileprivate func isSamePassage(as other: Highlight) -> Bool {
        start != nil && notFound != true && other.notFound != true && (part, page) == (other.part, other.page)
            && (start, length) == (other.start, other.length)
    }
}
