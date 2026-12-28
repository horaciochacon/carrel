import Foundation

/// `library.bib`, for whoever cites from the library.
extension LibraryStore {
    static let bibliography = "library.bib"
    private static let bibliographyMark = "% Made by Carrel from every entry.bib."

    /// Several changes close together, such as a sync, are written once, and none holds up `load`.
    func updateBibliographySoon() {
        guard bibliographyTask == nil, !isClosed else { return }
        bibliographyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            await self?.updateBibliography()
        }
    }

    func updateBibliography() {
        bibliographyTask?.cancel()
        bibliographyTask = nil
        guard isLoaded, !isClosed, folderProblem == nil else { return }
        let url = root.appending(path: Self.bibliography)
        do {
            let old = try SafeFile.read(url)
            // The folder may have held a file of this name before Carrel came to it.
            if let old, !old.isEmpty, !old.starts(with: Self.bibliographyMark.utf8) {
                bibliographyProblem =
                    "\(Self.bibliography) was not made by Carrel, so it is not kept up to date. Move it away to get one that is."
                return
            }
            // The folder may stand empty only because the disk with the library is not there.
            if old == nil, records.isEmpty { return bibliographyProblem = nil }
            let new = Data(bibliographyText().utf8)
            if new != old { try SafeFile.write(new, to: url, replacing: old.map(SafeFile.digest)) }
            bibliographyProblem = nil
        } catch is SafeFile.ChangedMeanwhile {
            updateBibliographySoon()
        } catch {
            bibliographyProblem = "\(Self.bibliography) could not be written. \(error.localizedDescription)"
        }
    }

    private func bibliographyText() -> String {
        let sorted = records.sorted { $0.key < $1.key }
        let unread = sorted.filter { $0.value.entryProblem != nil }.map(\.key)
        var head = Self.bibliographyMark + " Changes made here are lost.\n"
        if !unread.isEmpty { head += "% Left out, because entry.bib cannot be read: \(unread.joined(separator: ", "))\n" }
        let entries = sorted.filter { $0.value.entryProblem == nil }.map { BibTeX.format($0.value.paper.reference) }
        return ([head] + entries).joined(separator: "\n")
    }
}
