import Kit
import Library
import Observation
import Reader
import SwiftUI

/// Puts another file in the place of a PDF, with the highlights at their new places. It first says how
/// many of them the new file has.
@MainActor @Observable final class ReplacePDF: Form {
    private let key: String
    private let part: PDFPart
    private let file: URL
    @ObservationIgnored private let replace: @MainActor ([Highlight]) async throws -> Void

    /// What each highlight was when it was looked for, and what came of it.
    private var looked: [String: (was: Highlight, now: Highlight)] = [:]
    /// The file as it was when it was searched. Another may have its name by now.
    @ObservationIgnored private var searched: FileStamp?
    private(set) var count: (found: Int, lost: Int)?
    /// Why the PDF that is there now cannot be opened.
    private var oldProblem: PDFProblem?
    @ObservationIgnored private var looking: Task<Void, Never>?

    /// - Parameter replace: only for tests, which cannot bring about everything that may go wrong.
    init(
        _ part: PDFPart, of key: String, with file: URL, in workspace: Workspace,
        replace: (@MainActor ([Highlight]) async throws -> Void)? = nil
    ) {
        (self.key, self.part, self.file) = (key, part, file)
        self.replace = replace ?? { try await workspace.store.replacePDF(part.id, in: key, with: file, relocated: $0) }
        super.init("Replace “\(part.label)”", in: workspace)
        looking = Task { [weak self] in await self?.look() }
    }

    override var mainTitle: String { "Replace" }
    override var canSubmit: Bool { !isWorking && count != nil }
    /// Highlights lose their place in the PDF.
    override var isCareful: Bool { (count?.lost ?? 0) > 0 }
    override var status: String? {
        isWorking ? "Replacing…" : count == nil && problem == nil ? "Looking for your highlights in the new PDF…" : nil
    }
    override func stop() { looking?.cancel() }

    override var content: AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                FormNote("“\(file.lastPathComponent)” takes its place in “\(workspace.catalogue.title(key))”.")
                ForEach(outcome, id: \.self) { Text($0).type(.ui).fixedSize(horizontal: false, vertical: true) }
            })
    }

    var outcome: [String] {
        guard let count else { return [] }
        let trash = oldProblem == .missing ? [] : ["The PDF that is there now goes to the Trash."]
        guard count.found + count.lost > 0 else { return ["This PDF has no highlights."] + trash }
        if count.lost == 0 { return ["Highlights found in the new PDF: all \(count.found)."] + trash }
        return ["Highlights found in the new PDF: \(count.found). Not found: \(count.lost)."] + [whyLost].compactMap(\.self)
            + ["Those not found stay in the list with their thoughts, and are marked."] + trash
    }

    /// The words around a highlight, which tell its place, are only in the PDF it was made in.
    private var whyLost: String? {
        let why: String? =
            switch oldProblem {
            case .missing: "is not in its folder"
            case .damaged: "is damaged"
            case .locked: "asks for a password"
            case nil: nil
            }
        return why.map { "The earlier PDF \($0), so highlights are only found where they stand in the new one exactly as before." }
    }

    /// Those of this PDF as the files have them now.
    private func highlights() async -> [Highlight] {
        await workspace.store.paper(key)?.highlights.filter { $0.part == part.id } ?? []
    }

    private func look() async {
        do {
            try await workspace.settle()
            _ = try await lookAgain()
        } catch {
            if !Task.isCancelled { problem = Self.words(error) }
        }
    }

    /// Looks for those that are new or were changed since the last time.
    /// - Returns: whether the user has not been told of what came of it.
    private func lookAgain() async throws -> Bool {
        let stamp = await FileStamp.of(file), isOther = stamp != searched
        if isOther { looked = [:] }
        let now = await highlights()
        let new = now.filter { looked[$0.id]?.was != $0 }
        if count == nil || isOther || !new.isEmpty {
            // Also without any, since this is what opens the new file.
            let old = workspace.store.url(of: part, in: key)
            let (found, lost) = try await relocate(new, in: file, from: old)
            oldProblem = await Reader.problem(opening: old)
            try Task.checkCancellation()
            let places = Dictionary(found.map { ($0.id, $0) }) { $1 }
            for highlight in new where places[highlight.id] != nil || lost.contains(highlight.id) {
                var moved = places[highlight.id] ?? highlight
                if places[highlight.id] == nil { moved.notFound = true }
                looked[highlight.id] = (highlight, moved)
            }
            searched = stamp
        }
        let ids = Set(now.map(\.id))
        looked = looked.filter { ids.contains($0.key) }
        let lost = looked.values.count { $0.now.notFound == true }
        let result = (found: looked.count - lost, lost: lost)
        defer {
            count = result
            if focus == nil { begin() }
        }
        return count.map { $0 != result || isOther } ?? true
    }

    override func submit() {
        guard canSubmit else { return }
        work { [self] in
            do {
                try await workspace.settle()
                // The highlights or the file are not what they were, so neither is what the user agreed to.
                if try await lookAgain() { throw Refusal("Something was changed meanwhile. Look at the numbers again.") }
                try await replace(looked.values.map(\.now))
                workspace.forgetUndo(of: key)
            } catch let error as LibraryError {
                switch error {
                // The form closes, and where the earlier PDF is has to stay in sight.
                case .changedOutside, .notPutBack: workspace.notice = error.localizedDescription
                default: throw Refusal("The PDF was not replaced. \(error.localizedDescription)")
                }
            } catch {
                throw Refusal(Self.words(error))
            }
        }
    }

    private static func words(_ error: any Error) -> String {
        switch error as? PDFProblem {
        case .locked: "The new PDF asks for a password. Export a copy without it, and choose that."
        case .damaged: "The new file cannot be read as a PDF. It may be damaged or not complete."
        case .missing: "The new file is not there any more."
        case nil: error.localizedDescription
        }
    }
}
