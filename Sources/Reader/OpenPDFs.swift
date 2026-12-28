import Foundation
import Kit
import Library
import PDFKit

/// The PDFs in memory: the last ten that were shown or read ahead, of papers that have a tab. Going
/// to one of them takes no time. Each takes some 40 to 50 MB, nearly all of it drawn pages.
@MainActor final class OpenPDFs {
    static let most = 10

    private weak var workspace: Workspace?
    /// The one shown last at the end.
    private var open: [(paper: String, pdf: ReadingPDF)] = []
    private var watches: [Watch] = []
    /// Tells when the Mac runs out of memory.
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private var ahead: ReadAhead?

    init(workspace: Workspace) {
        self.workspace = workspace
        watches = [
            Watch { [weak self, weak workspace] in
                guard let self, let papers = workspace?.openPapers else { return }
                open.removeAll { !papers.contains($0.paper) }
            },
            Watch { [weak self, weak workspace] in
                guard let self, let width = workspace?.configuration[ReaderSettings.width] else { return }
                open.forEach { $0.pdf.view.width = width }
            },
        ]
        pressure.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.keepOnlyTheOneOnShow() } }
        pressure.activate()
        ahead = ReadAhead(workspace: workspace, pdfs: self)
    }

    isolated deinit { pressure.cancel() }

    /// The others are read again when their tab is shown.
    func keepOnlyTheOneOnShow() {
        ahead?.stop()
        open.removeAll { !isOnShow($0.pdf) }
    }

    /// Nobody but this holds a PDF, so letting go of the one on show would leave a dead page. That is the
    /// one whose pages are in the reader, and for a moment also the one that will be there next.
    private func isOnShow(_ pdf: ReadingPDF) -> Bool {
        pdf.file == shown || (pdf.view.window != nil && ahead?.holds(pdf) != true)
    }

    /// The file of the PDF that the current tab shows.
    private var shown: URL? {
        guard let workspace, let paper = workspace.shownPaper, let part = workspace.shownPart else { return nil }
        return workspace.store.url(of: part, in: paper.id)
    }

    static func of(_ workspace: Workspace) -> OpenPDFs { workspace.state(OpenPDFs.init(workspace:)) }

    /// The PDF if it is in memory, which makes it the latest.
    func ready(_ file: URL) -> ReadingPDF? {
        guard let place = open.firstIndex(where: { $0.pdf.file == file }) else { return nil }
        let entry = open.remove(at: place)
        open.append(entry)
        return entry.pdf
    }

    /// Reads the file away from the interface. It is kept only if the paper still has a tab by then and
    /// the task was not cancelled. Otherwise nobody would let go of it.
    /// - Parameter isAhead: nobody has asked for it yet, so it does not become the latest.
    func read(_ file: URL, of paper: String, isAhead: Bool = false) async throws(PDFProblem) -> ReadingPDF {
        let (document, data, stamp) = try await Self.load(file)
        // The user may have left its tab meanwhile.
        let isLatest = !isAhead && file == shown
        // Two that asked for the same one get the same one.
        if let there = pdf(file), there.stamp == stamp { return isLatest ? ready(file) ?? there : there }
        let pdf = ReadingPDF(
            file: file, stamp: stamp, document: document, data: data, width: workspace?.configuration[ReaderSettings.width] ?? .full)
        guard !Task.isCancelled, workspace?.openPapers.contains(paper) == true else { return pdf }
        open.removeAll { $0.pdf.file == file }
        open.insert((paper, pdf), at: isLatest ? open.count : max(0, open.count - 1))
        while open.count > Self.most, let oldest = open.firstIndex(where: { !isOnShow($0.pdf) }) { open.remove(at: oldest) }
        return pdf
    }

    func forget(_ file: URL) { open.removeAll { $0.pdf.file == file } }

    var files: [URL] { open.map(\.pdf.file) }
    /// The same as `ready`, without making it the latest.
    func pdf(_ file: URL?) -> ReadingPDF? { open.first { $0.pdf.file == file }?.pdf }

    @concurrent nonisolated private static func load(
        _ file: URL
    ) async throws(PDFProblem) -> sending (document: PDFDocument, data: Data, stamp: FileStamp?) {
        let stamp = FileStamp(file)
        let (document, data) = try readPDF(file)
        // Done here, as it takes a moment the first time.
        // PDFKit makes the views of the first two pages at once, wherever the user is.
        for number in 0..<min(2, document.pageCount) { _ = document.page(at: number)?.annotations }
        return (document, data, stamp)
    }
}

extension ReaderFeature {
    /// Whether a PDF is in memory, so that its tab shows at once.
    @MainActor public static func keeps(_ file: URL, in workspace: Workspace) -> Bool { OpenPDFs.of(workspace).files.contains(file) }
}
