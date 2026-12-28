import Foundation
import Kit
import Library
import Observation
import Sources
import SwiftUI

/// Finds papers in Zotero and adds the ones the user ticks. The list can be narrowed to a collection,
/// which is chosen in the same place.
@MainActor @Observable final class ZoteroPicker: Form {
    enum Stop { static let find = "find", list = "list", collection = "collection", highlights = "highlights" }

    private(set) var library: ZoteroLibrary?
    /// The papers in Carrel that are those in Zotero, by the number of the one in Zotero.
    private(set) var known: [ZoteroPaper.ID: String] = [:]
    /// Those that fit what is typed.
    private(set) var papers: [ZoteroPaper] = []
    private(set) var ticked: Set<ZoteroPaper.ID> = []
    /// nil for all of Zotero.
    private(set) var collection: ZoteroCollection?
    var bringsHighlights = true
    /// nil while the user has not gone to any.
    private(set) var row: Int?
    private(set) var text = ""

    /// The collections stand where the papers were.
    private(set) var isChoosing = false
    /// nil is all of Zotero.
    private(set) var places: [ZoteroCollection?] = []
    /// What was there before, to come back to.
    @ObservationIgnored private var before: (text: String, row: Int?) = ("", nil)

    private var progress: String?
    /// No other paper is begun.
    private var isEnding = false
    @ObservationIgnored private var isCancelled = false
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(in workspace: Workspace) {
        super.init("Add from Zotero", in: workspace)
        begin()
        reading = Task { [weak self] in
            do {
                let library = try await ZoteroLibrary.read(from: workspace.configuration[AppSettings.zotero])
                guard !Task.isCancelled else { return }
                self?.take(library)
            } catch {
                if !Task.isCancelled { self?.problem = error.localizedDescription }
            }
        }
    }

    private func take(_ library: ZoteroLibrary) {
        let shelf = Shelf(workspace.catalogue)
        for paper in library.papers { known[paper.id] = shelf.key(of: paper) }
        self.library = library
        find()
    }

    // MARK: The list

    var count: Int { isChoosing ? places.count : papers.count }
    var marked: Int { min(row ?? 0, max(count - 1, 0)) }

    /// Nothing is, until the user has looked for something or gone to a row.
    func isMarked(_ place: Int) -> Bool { place == marked && (row != nil || !text.isEmpty) }

    func type(_ text: String) {
        guard text != self.text else { return }
        self.text = text
        row = nil
        find()
    }

    private func find() {
        guard let library else { return }
        let words = SearchText.fold(text).split { $0 <= UInt8(ascii: " ") }.map(Array.init)
        if isChoosing {
            places = [nil] + library.collections
            if !words.isEmpty {
                places = library.collections.filter {
                    SearchText.holds(words, in: SearchText.fold(($0.path + [$0.name, $0.group ?? ""]).joined(separator: "\n")))
                }
            }
        } else {
            papers = library.papers.filter { paper in collection.map { paper.collections.contains($0.id) } != false && paper.holds(words) }
        }
    }

    /// Those to add: the ones with a tick, or else the marked one, if the user has looked for it.
    var chosen: [ZoteroPaper] {
        guard ticked.isEmpty else { return library?.papers.filter { ticked.contains($0.id) } ?? [] }
        return !isChoosing && papers.indices.contains(marked) && isMarked(marked) ? [papers[marked]] : []
    }

    func mark(_ place: Int) { if count > 0 { row = max(0, min(place, count - 1)) } }

    /// Space, or a click.
    func tick(_ place: Int) {
        guard !isWorking else { return }
        mark(place)
        if isChoosing { return choose(place) }
        guard papers.indices.contains(place) else { return }
        ticked.formSymmetricDifference([papers[place].id])
    }

    // MARK: Collections

    func showCollections() {
        guard library != nil, !isWorking, !isChoosing else { return }
        before = (text, row)
        isChoosing = true
        clear()
        row = places.firstIndex { $0?.id == collection?.id }
        go(to: Stop.find)
    }

    private func clear() {
        (text, row) = ("", nil)
        empty(Stop.find)
        find()
    }

    private func choose(_ place: Int) {
        guard places.indices.contains(place) else { return }
        let isOther = places[place]?.id != collection?.id
        collection = places[place]
        goBack()
        if isOther { row = nil }
    }

    private func goBack() {
        isChoosing = false
        (text, row) = before
        find()
        go(to: Stop.list)
    }

    // MARK: The form

    override var width: CGFloat { 680 }
    override var content: AnyView { AnyView(ZoteroPickerView(form: self)) }
    override var stops: [Form.Stop] {
        [.text(Stop.find), .keys(Stop.list)] + (isChoosing ? [] : [.keys(Stop.collection), .keys(Stop.highlights)])
    }

    override var mainTitle: String {
        if isChoosing { return "Show" }
        let chosen = chosen
        if !chosen.isEmpty, chosen.allSatisfy({ known[$0.id] != nil }) { return "Add What Is New" }
        return chosen.count > 1 ? "Add \(chosen.count) Papers" : "Add Paper"
    }
    override var canSubmit: Bool { !isWorking && (isChoosing ? !places.isEmpty : !chosen.isEmpty) }
    override var status: String? {
        isWorking && isEnding ? "Ending after this one…" : progress ?? (library == nil && problem == nil ? "Reading Zotero…" : nil)
    }
    override var unfinished: String? { ticked.isEmpty ? nil : ticked.count == 1 ? "one paper ticked" : "\(ticked.count) papers ticked" }
    override func stop() { reading?.cancel() }

    /// Escape goes back to the papers first.
    override func close() {
        if isWorking { (isEnding, isCancelled) = (true, true) } else if isChoosing { goBack() } else { super.close() }
    }
    override var canCancel: Bool { !isEnding }
    override func finishEarly() { isEnding = true }

    override func arrow(_ offset: Int) -> Bool {
        mark(isMarked(marked) ? marked + offset : marked)
        return true
    }

    override func press(_ key: Key, at stop: String) {
        guard key.modifiers.isEmpty else { return }
        switch (key.character, stop) {
        case ("/", _): go(to: Stop.find)
        case ("c", _): showCollections()
        case (" ", Stop.collection): showCollections()
        case (" ", Stop.highlights): bringsHighlights.toggle()
        case (" ", _): tick(marked)
        case ("g", _): mark(0)
        case ("G", _): mark(count - 1)
        case ("j", _), ("\u{F701}", _): _ = arrow(1)
        case ("k", _), ("\u{F700}", _): _ = arrow(-1)
        default: break
        }
    }

    override func submit() {
        if isChoosing { return choose(marked) }
        guard canSubmit else { return }
        let chosen = chosen, importing = ZoteroImport(workspace: workspace, bringsHighlights: bringsHighlights)
        // Those that do not come keep their tick.
        ticked = Set(chosen.map(\.id))
        (isWorking, isEnding, isCancelled, problem) = (true, false, false, nil)
        Task {
            var done: [ZoteroImport.Outcome] = [], failed: [String] = []
            for (place, paper) in chosen.enumerated() where !isEnding {
                progress = chosen.count == 1 ? "Adding…" : "Adding \(place + 1) of \(chosen.count)…"
                do {
                    let outcome = try await importing.bring(paper)
                    done.append(outcome)
                    known[paper.id] = outcome.key
                    if let problem = outcome.problem {
                        failed.append("Not all of “\(paper.title)” came. \(problem)")
                    } else {
                        ticked.remove(paper.id)
                    }
                } catch {
                    failed.append("“\(paper.title)” was not added. \(error.localizedDescription)")
                }
            }
            (isWorking, progress) = (false, nil)
            finish(done, failed: failed)
        }
    }

    private func finish(_ done: [ZoteroImport.Outcome], failed: [String]) {
        if !done.isEmpty { Shell.of(workspace).news = Self.words(for: done) }
        findPDFs(for: done)
        guard failed.isEmpty else {
            isEnding = false
            return problem =
                failed.prefix(2).joined(separator: " ") + (failed.count > 2 ? " And \(failed.count - 2) more, which are still ticked." : "")
        }
        // The user is leaving, and is asked about those that were not begun.
        guard ticked.isEmpty || isCancelled else { return isEnding = false }
        close()
        if done.count == 1 { workspace.open(done[0].key) }
    }

    /// One after the other, so that the open archives are not asked for all of them at once.
    private func findPDFs(for done: [ZoteroImport.Outcome]) {
        let bare = done.filter { $0.isNew && $0.pdfs == 0 }.map(\.key)
        Task { [weak workspace] in
            for key in bare {
                guard let workspace else { return }
                let fetch = Shell.of(workspace).fetch
                fetch.begin(key, isNew: true, in: workspace)
                while fetch.isBusy(with: key) { try? await Task.sleep(for: .milliseconds(100)) }
            }
        }
    }

    private static func words(for done: [ZoteroImport.Outcome]) -> String {
        func sum(_ what: KeyPath<ZoteroImport.Outcome, Int>) -> Int { done.reduce(0) { $0 + $1[keyPath: what] } }
        func count(_ number: Int, _ one: String) -> String { "\(number) \(one)\(number == 1 ? "" : "s")" }
        let new = done.count(where: \.isNew), highlights = sum(\.highlights), pdfs = done.filter { !$0.isNew }.reduce(0) { $0 + $1.pdfs }
        let came = [(new, "paper"), (pdfs, "PDF"), (highlights, "highlight")].filter { $0.0 > 0 }.map(count)
        var words = came.isEmpty ? "Nothing in Zotero was new." : "Added \(came.inWords) from Zotero."
        func stayed(_ number: Int, _ what: String, _ why: String) {
            if number > 0 { words += " \(count(number, what)) stayed there, \(why)." }
        }
        stayed(sum(\.drawings), "drawing", "as Carrel shows none")
        stayed(sum(\.unplaced), "marked area", "without a place in the PDF here")
        stayed(sum(\.homeless), "highlight", "as no PDF for them is on this Mac")
        return words
    }
}
