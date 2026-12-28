import AppKit
import Kit
import Library
import PDFKit
import UniformTypeIdentifiers

/// The copies that are being made.
@MainActor final class Exports {
    /// The PDFs they are made of.
    var files: Set<URL> = []
    /// What went wrong with one, for whoever waits for it.
    var failure: String?
    /// For tests: how long a copy takes.
    var beforeExporting: () async -> Void = {}

    static func of(_ workspace: Workspace) -> Exports { workspace.state { _ in Exports() } }
}

/// A copy of the PDF for other programs and other people.
extension ReaderController {
    static let exportingText = "Exporting…"

    private var exports: Exports { .of(workspace) }

    func exportPDF() {
        guard let pdf, let paper, let part, !exports.files.contains(pdf.file) else { return }
        let file = pdf.file
        // Two PDFs of one paper must not ask for the same name.
        let label = part.isMain ? "" : " \(part.label.replacing("/", with: "-").replacing(":", with: "-"))"
        Task {
            guard let place = await askWhere("\(paper.id)\(label) with highlights.pdf", view.window),
                exports.files.insert(file).inserted
            else { return }
            showExporting()
            // As they are now, for the user may have taken a while.
            let latest = workspace.catalogue.paper(paper.id) ?? paper
            let marks = edits.highlights(of: latest).filter { $0.part == part.id }
            await exports.beforeExporting()
            do {
                let missing = try await Self.export(file, highlights: marks, thoughts: latest.thoughts, to: place)
                var text = "Saved as \((place.path as NSString).abbreviatingWithTildeInPath)"
                if missing > 0 { text += ", without \(missing) that \(missing == 1 ? "is" : "are") not in this PDF" }
                // The page may be gone by now, and the line at its foot with it.
                if let reader = endExporting(file) { reader.tell(text) } else { workspace.notice = "\(text)." }
            } catch {
                endExporting(file)
                let problem = "The copy was not saved. \(error.localizedDescription)"
                exports.failure = problem
                workspace.notice = problem
            }
        }
    }

    /// Quitting halfway would leave no copy, and a part of one under a hidden name.
    /// - Returns: what went wrong meanwhile.
    static func waitForExports(in workspace: Workspace) async -> String? {
        let exports = Exports.of(workspace)
        guard !exports.files.isEmpty else { return nil }
        // Of an earlier one the user knows.
        exports.failure = nil
        let waiting = "Carrel waits until the copy of the PDF is saved."
        workspace.notice = waiting
        while !exports.files.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        if workspace.notice == waiting { workspace.notice = nil }
        return exports.failure
    }

    /// Stays at the foot of the page for as long as the PDF on show is being exported.
    func showExporting() {
        hint.standing = pdf.map { exports.files.contains($0.file) } == true ? Self.exportingText : nil
        view.needsLayout = true
    }

    /// - Returns: the reader that shows the PDF, if any. It need not be the one that began.
    @discardableResult private func endExporting(_ file: URL) -> ReaderController? {
        exports.files.remove(file)
        guard let reader = workspace.reader as? ReaderController, reader.pdf?.file == file else { return nil }
        reader.showExporting()
        return reader
    }

    /// Reads the file anew, as the document on show has the highlights on its pages already.
    /// - Returns: how many highlights have no place in it.
    @concurrent nonisolated private static func export(
        _ file: URL, highlights: [Highlight], thoughts: [String: String], to place: URL
    ) async throws -> Int {
        // A paper's folder is in the library's.
        let library = file.deletingLastPathComponent().deletingLastPathComponent()
        if let problem = ExportProblem.with(place, library: library) { throw problem }
        guard let document = try? openPDF(file) else { throw ExportProblem.notWritten("“\(file.lastPathComponent)” cannot be read.") }
        try exportCopy(of: document, highlights: highlights, thoughts: thoughts, to: place)
        return highlights.count { !$0.hasPlace(in: document) }
    }

    static func askWithPanel(_ name: String, over window: NSWindow?) async -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = name
        panel.message = "The copy has your highlights and thoughts, for Preview, Zotero and other programs."
        panel.prompt = "Export"
        let answer = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
        return answer == .OK ? panel.url : nil
    }
}
