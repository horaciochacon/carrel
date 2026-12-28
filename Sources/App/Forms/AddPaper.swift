import Foundation
import Kit
import Library
import Observation
import Sources
import SwiftUI

/// Adds a paper from a PDF, a DOI or what the user types, or another PDF to a paper.
///
/// It fills in as answers arrive. What the user has typed is never written over, and nothing that is
/// only likely is taken without them.
@MainActor @Observable final class AddPaper: Form {
    enum Kind: String { case part, paper }

    /// A paper that is in the library.
    struct Owner: Equatable {
        let key: String
        let title: String
        let hasPDF: Bool
    }

    private(set) var kind: Kind
    /// Whether the user may choose between the two.
    private(set) var offersKinds: Bool
    /// The paper that gets another PDF.
    private(set) var owner: Owner?
    var label = ""
    private(set) var pdf: URL?

    private(set) var doi = ""
    private var paperDetails = PaperDetails()
    @ObservationIgnored private var isFromPDF = false
    /// The DOI that was looked up last, whatever came of it.
    private var asked: String?
    /// The DOI was found in the PDF, and nothing says that it is this paper's.
    private(set) var isDoubtful = false
    /// The paper that has this DOI already.
    private(set) var known: Owner?
    /// The paper that the PDF says it is a supplement to.
    private(set) var supplement: Owner?
    /// Why the PDF may not be that of the DOI the user gave.
    private(set) var doubt: String?

    private enum Question: Equatable { case pdf(URL), doi(String) }
    private struct Answer: Sendable {
        /// nil when no source knows what to do with it.
        var draft: Draft?
        var source = ""
    }
    private struct Pair: Equatable { let pdf: URL, doi: String }

    /// Finds the reference.
    @ObservationIgnored private lazy var lookup = Lookup<Question, Answer> { [weak self] in
        try await self?.ask($0) ?? Answer()
    } answered: { [weak self] in
        self?.take($1, to: $0)
    }
    /// Looks at a PDF beside a DOI that the user gave.
    @ObservationIgnored private lazy var comparing = Lookup<Pair, PDFLook> {
        try await AddPaper.look(at: $0)
    } answered: { [weak self] in
        self?.take($1, to: $0)
    }

    /// What is wrong with the reference, while the form shows the other side.
    @ObservationIgnored private var problemOfPaper: String?

    /// Whether the PDF was searched, which happens once and only for a new paper.
    @ObservationIgnored private var hasRead = false
    /// Return was pressed before the answer came.
    private var waitsTo: Action?
    /// It is in the library, and only has to be shown.
    private var isSaved = false
    @ObservationIgnored private var isStopped = false

    /// - Parameters:
    ///   - pdf: what the user dropped or chose.
    ///   - key: the paper that the PDF may belong to.
    ///   - offersKinds: whether it could be a new paper too.
    ///   - asPaper: whether it begins as a new paper all the same.
    init(in workspace: Workspace, pdf: URL? = nil, to key: String? = nil, offersKinds: Bool = false, asPaper: Bool = false) {
        kind = key == nil || offersKinds && asPaper ? .paper : .part
        self.offersKinds = offersKinds
        self.pdf = pdf
        super.init(key != nil && !offersKinds ? "Add a PDF" : "Add a Paper", in: workspace)
        if let key {
            owner = paper(key)
            label = defaultLabel(for: key)
        }
        begin()
        if kind == .paper { readPDF() }
    }

    private func paper(_ key: String) -> Owner {
        Owner(key: key, title: workspace.catalogue.title(key), hasPDF: workspace.catalogue.paper(key)?.parts.isEmpty == false)
    }

    private func defaultLabel(for key: String) -> String {
        guard let paper = workspace.catalogue.paper(key), paper.hasPublishedText else { return "Main text" }
        return paper.freeLabel("Appendix")
    }

    // MARK: The form

    var details: TypedDetails { paperDetails.typed }
    var names: String { paperDetails.names }

    override var content: AnyView { AnyView(AddPaperView(form: self)) }
    override var stops: [Form.Stop] { stopsNow }
    override func press(_ key: Key, at stop: String) { pressed(key, at: stop) }

    override var status: String? {
        if isSaved { return "Opening…" }
        if isWorking { return "Adding…" }
        guard isAsking else { return nil }
        let what = if case .doi = lookup.question { "Looking up the DOI" } else { "Reading the PDF" }
        return waitsTo != nil ? what + " before adding…" : what + "…"
    }

    enum Action { case add, lookUp, open, addToKnown, addPart }

    /// What Return does.
    var action: Action {
        if kind == .part { return .addPart }
        if let known, !passesOverDOI { return pdf != nil && !known.hasPDF && !isDoubtful ? .addToKnown : .open }
        return needsLookUp ? .lookUp : .add
    }

    private var isAsking: Bool { kind == .paper && (lookup.question != nil || comparing.question != nil) }
    private var typedDOI: String? { Registry.doi(from: doi) }
    /// The user has typed a title beside a DOI that may be another paper's.
    private var passesOverDOI: Bool { isDoubtful && paperDetails.hasTitle }

    private var needsLookUp: Bool {
        guard !doi.allSatisfy(\.isWhitespace), paperDetails.found == nil, lookup.question == nil else { return false }
        // Without a title there is nothing else to go on. With one, the user has passed over the DOI
        // that was found, or knows that nobody answers for the one they typed.
        if isDoubtful || typedDOI != nil && typedDOI == asked { return !paperDetails.hasTitle }
        return true
    }

    override var mainTitle: String {
        switch action {
        case .add: "Add Paper"
        case .lookUp: asked != nil && asked == typedDOI && !isDoubtful ? "Try Again" : "Look Up"
        case .open: "Open It"
        case .addToKnown: "Add This PDF to It"
        case .addPart: "Add PDF"
        }
    }

    override var canSubmit: Bool {
        guard !isWorking, !isSaved else { return false }
        return kind == .part ? pdf != nil : waitsTo == nil
    }

    override var unfinished: String? {
        guard !isSaved else { return nil }
        // Return was pressed, so for the user it is as good as added.
        let isAsked = waitsTo != nil
        let words =
            kind == .part
            ? [label].filter { label in owner.map { defaultLabel(for: $0.key) } != label && !label.allSatisfy(\.isWhitespace) }
            : (isFromPDF && !isAsked || doi.allSatisfy(\.isWhitespace) ? [] : [doi])
                + (isAsked && paperDetails.hasTitle ? [details.title] : paperDetails.written)
        if words.isEmpty { return isAsked ? pdf.map { "“\($0.lastPathComponent)”" } : nil }
        return words.map { "“\($0)”" }.joined(separator: ", ")
    }

    /// Whether the PDF can go to the paper that is there already, other than by the main button.
    var offersKnown: Bool { known != nil && pdf != nil && action == .open }
    var offersDOI: Bool { passesOverDOI && !isAsking }
    /// Nobody has to wait for an answer when they have typed the details.
    var offersByHand: Bool { isAsking && paperDetails.hasTitle }

    /// The key that the paper will have.
    var key: String? { paperDetails.hasTitle && (known == nil || passesOverDOI) ? reference().key : nil }

    // MARK: What the user does

    override func left(_ stop: String) {
        // A lookup begins when the DOI is whole, and never for each letter.
        if stop == Stop.doi, !isDoubtful, !doi.allSatisfy(\.isWhitespace), typedDOI == nil || typedDOI != asked { lookUp() }
    }

    func choose(_ kind: Kind) {
        guard kind != self.kind, !isWorking, !isSaved else { return }
        // Neither side shows what is wrong with the other.
        (problem, problemOfPaper) = kind == .paper ? (problemOfPaper, nil) : (nil, problem)
        waitsTo = nil
        self.kind = kind
        if kind == .paper { return readPDF() }
        // Nothing is looked up for an appendix. What the user asked for by its DOI goes on.
        if case .pdf = lookup.question {
            lookup.stop()
            hasRead = false
        }
    }

    /// The user says that the DOI found in the PDF is the paper's.
    func useDOI() {
        lookUp()
        go(to: Stop.title)
    }

    /// The PDF belongs to a paper that is there. The user sees what will happen before it does.
    func addPart(to owner: Owner) {
        self.owner = owner
        label = defaultLabel(for: owner.key)
        offersKinds = true
        choose(.part)
        go(to: Stop.label)
    }

    func write(doi text: String) {
        waitsTo = nil
        let isPasted = Self.inserted(in: text, from: doi) > 1
        let before = typedDOI
        doi = text
        guard typedDOI != before || asked == nil else { return }
        // The answer to the DOI that was there is not about this one.
        lookup.stop()
        comparing.stop()
        hasRead = true
        clear()
        if isPasted, typedDOI != nil { lookUp() }
    }

    /// How many letters came in at once. A pasted text may be as long as the one it takes the place of.
    private static func inserted(in new: String, from old: String) -> Int {
        let before = new.commonPrefix(with: old).count
        let after = zip(new.dropFirst(before).reversed(), old.dropFirst(before).reversed()).prefix { $0 == $1 }.count
        return new.count - before - after
    }

    func write(title: String) { write(title, in: .title) }
    func write(authors: String) { write(authors, in: .authors) }
    func write(year: String) { write(year, in: .year) }

    private func write(_ text: String, in field: PaperDetails.Field) {
        paperDetails.write(text, in: field)
        // Whoever goes on typing is not done.
        waitsTo = nil
        problem = nil
    }

    func choosePDF() {
        let shell = Shell.of(workspace)
        Task {
            guard let file = await shell.pickPDF() else { return }
            take(file)
        }
    }

    /// Another file takes the place of the one there, if there is one.
    func take(_ file: URL) {
        guard !isWorking, !isSaved else { return }
        pdf = file
        (problem, problemOfPaper) = (nil, nil)
        waitsTo = nil
        if case .pdf = lookup.question { lookup.stop() }
        comparing.stop()
        // What was found belongs to the PDF before, but not what the user looked up.
        if isFromPDF {
            doi = ""
            lookup.stop()
            clear()
        }
        (supplement, doubt, hasRead) = (nil, nil, false)
        if kind == .paper { readPDF() }
    }

    override func stop() {
        isStopped = true
        lookup.stop()
        comparing.stop()
    }

    // MARK: Looking up

    private func clear() {
        paperDetails.clear()
        (asked, known, problem, problemOfPaper, doubt, isDoubtful, isFromPDF) = (nil, nil, nil, nil, nil, false, false)
    }

    private func readPDF() {
        guard let pdf, !hasRead else { return }
        hasRead = true
        // The user has said which paper it is.
        guard doi.allSatisfy(\.isWhitespace), paperDetails.found == nil else { return compare() }
        lookup.ask(.pdf(pdf))
    }

    private static func look(at pair: Pair) async throws -> PDFLook {
        try await PDFLook.at(pair.pdf, beside: pair.doi)
    }

    private func compare() {
        if let pdf, let doi = typedDOI, !isFromPDF { comparing.ask(Pair(pdf: pdf, doi: doi)) }
    }

    private func lookUp() {
        guard let doi = typedDOI else {
            problem = "This is not a DOI or an arXiv number. Correct it, or leave it empty and type the details."
            return
        }
        problem = nil
        (asked, isDoubtful, isFromPDF) = (doi, false, false)
        known = workspace.catalogue.key(doi: doi).map(paper)
        if known == nil { lookup.ask(.doi(doi)) } else { lookup.stop() }
        compare()
    }

    private func ask(_ question: Question) async throws -> Answer {
        let input: SourceInput =
            switch question {
            case .pdf(let file): .file(file)
            case .doi(let doi): .text(doi)
            }
        for source in workspace.registry.sources {
            if let draft = try await source.draft(from: input, used: usedKeys) { return Answer(draft: draft, source: source.id) }
        }
        return Answer()
    }

    /// An answer may come while the user is on the other side, where it says nothing.
    private func say(_ words: String?) { if kind == .paper { problem = words } else { problemOfPaper = words } }

    private func take(_ answer: Result<Answer, any Error>, to question: Question) {
        switch (question, answer) {
        case (.pdf(let file), _) where file != pdf || !doi.allSatisfy(\.isWhitespace): return
        case (.doi(let doi), _) where doi != typedDOI: return
        case (_, .failure(let error)): say([error.localizedDescription, paperDetails.stale()].compactMap(\.self).joined(separator: " "))
        case (.pdf(let file), .success(let answer)): take(answer, from: file)
        case (.doi, .success(let answer)):
            say(answer.draft?.problem)
            if let reference = answer.draft?.reference { fill(reference, from: answer.source) }
        }
        goOn()
    }

    private func take(_ answer: Answer, from file: URL) {
        guard let draft = answer.draft else {
            pdf = nil
            problem = "“\(file.lastPathComponent)” is not a PDF."
            return
        }
        problem = draft.problem
        if let doi = draft.doi {
            (self.doi, asked, isDoubtful, isFromPDF) = (doi, doi, draft.reference == nil, true)
            known = workspace.catalogue.key(doi: doi).map(paper)
        }
        if let reference = draft.reference {
            fill(reference, from: answer.source)
            // Nobody has seen it yet, so a Return from before it came does not add it.
            waitsTo = nil
        } else if let stale = paperDetails.stale() {
            problem = [problem, stale].compactMap(\.self).joined(separator: " ")
        }
        if let doi = draft.supplementTo {
            supplement = workspace.catalogue.key(doi: doi).map(paper)
            if supplement == nil {
                problem = [problem, "The paper it names, \(doi), is not in the library yet."].compactMap(\.self).joined(separator: " ")
            }
        }
    }

    private func take(_ look: Result<PDFLook, any Error>, to pair: Pair) {
        guard pair.pdf == pdf, pair.doi == typedDOI else { return }
        // What is wrong with the file is said when it is added.
        let look = try? look.get()
        doubt = look?.doubt
        supplement = look?.supplementTo.flatMap { workspace.catalogue.key(doi: $0) }.map(paper)
        goOn()
    }

    /// What Return was for, now that the answers are there. Anything new that the user should see first
    /// stops it.
    private func goOn() {
        guard let wanted = waitsTo, !isAsking else { return }
        waitsTo = nil
        if problem == nil, doubt == nil, action == wanted { submit() }
    }

    private func fill(_ reference: Reference, from source: String) {
        if let stale = paperDetails.fill(reference, from: source) { say(stale) }
    }

    // MARK: Adding

    private var usedKeys: Set<String> { Set(workspace.catalogue.papers.map(\.id)) }

    private func reference() -> Reference { paperDetails.reference(doi: doiToKeep, used: usedKeys) }
    private var doiToKeep: String? { isDoubtful ? nil : typedDOI }

    override func submit() {
        guard canSubmit else { return }
        if isAsking, [.add, .addToKnown].contains(action) {
            problem = nil
            waitsTo = action
            return
        }
        switch action {
        case .lookUp:
            lookUp()
            if let known, pdf == nil { open(known.key) }
        case .open: if let known { open(known.key) }
        case .addToKnown: if let known { addPDF(to: known, label: defaultLabel(for: known.key)) }
        case .addPart: if let owner { addPDF(to: owner, label: label) }
        case .add: add()
        }
    }

    func addByHand() {
        guard offersByHand, !isWorking, !isSaved else { return }
        lookup.stop()
        comparing.stop()
        waitsTo = nil
        add()
    }

    private func open(_ key: String) {
        close()
        workspace.open(key)
    }

    private func add() {
        guard paperDetails.hasTitle else {
            problem = "Give the paper a title."
            return go(to: Stop.title)
        }
        let year = details.year.trimmingCharacters(in: .whitespaces)
        guard year.isEmpty || year.count == 4 && year.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            problem = "Write the year with four digits, or leave it empty."
            return go(to: Stop.year)
        }
        isWorking = true
        problem = nil
        // As it was when the user said so, whatever they type while it is being saved.
        let (details, doi, pdf) = (paperDetails, doiToKeep, pdf)
        Task {
            do {
                let key = try await PaperSaving(workspace: workspace).add(pdf: pdf, source: details.source ?? "typed") {
                    details.reference(doi: doi, used: $0)
                }
                isWorking = false
                open(key)
                return Shell.of(workspace).fetch.begin(key, isNew: true, in: workspace)
            } catch LibraryError.alreadyHere(let key) {
                if await workspace.arrives({ workspace.catalogue.paper(key) != nil }) {
                    known = paper(key)
                } else {
                    problem = LibraryError.alreadyHere(key).localizedDescription
                }
            } catch {
                problem = "The paper was not added. \(error.localizedDescription)"
            }
            isWorking = false
        }
    }

    private func addPDF(to owner: Owner, label: String) {
        guard let pdf else { return }
        isWorking = true
        problem = nil
        let key = owner.key, catalogue = workspace.catalogue
        let had = Set(catalogue.paper(key)?.parts.map(\.id) ?? [])
        Task {
            do {
                let part = try await PaperSaving(workspace: workspace).addPDF(pdf, label: label, to: key)
                // The catalogue hears of it a moment later, and only then can it be shown. Until then the
                // user may close the form, and then stays where they are.
                (isSaved, isWorking) = (true, false)
                let isThere = await workspace.arrives { isStopped || catalogue.paper(key)?.part(part.id) != nil }
                guard !isStopped else { return }
                close()
                workspace.open(key, part: part.id)
                // Now that it has its PDF, its appendix may be had too.
                if had.isEmpty { Shell.of(workspace).fetch.begin(key, in: workspace) }
                if had.contains(part.id) {
                    workspace.notice = "This PDF is already there, as “\(part.label)”."
                } else if !isThere {
                    workspace.notice =
                        "“\(part.label)” was added, but the library has not been read again yet. It will show as soon as it is."
                }
            } catch {
                isWorking = false
                problem = "The PDF was not added. \(error.localizedDescription)"
            }
        }
    }
}
