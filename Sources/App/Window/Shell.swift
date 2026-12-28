import AppKit
import Kit
import Observation

/// What the window itself remembers: the search, the chosen group, the palette, and what has to
/// be pointed out. The commands in `LibraryFeature` reach the window through it.
@MainActor @Observable final class Shell {
    var query = ""
    /// Narrows "All papers"; nil for all of them.
    var group: String?
    let palette = PaletteModel()
    var keys: KeyMap
    /// What is wrong with the settings file, the features or the library folder.
    var problems: [String] = []
    /// Those the user has seen.
    var dismissed: Set<String> = []
    /// What was done, when that cannot be seen. It goes away by itself.
    var news: String? {
        didSet {
            newsTimer?.cancel()
            guard news != nil else { return }
            newsTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                if !Task.isCancelled { self?.news = nil }
            }
        }
    }
    @ObservationIgnored private var newsTimer: Task<Void, Never>?
    let pageCounts = PageCounts()
    let fetch = PaperFetch()
    let downloads = Downloads()
    /// Keys of the papers opened last, the latest first. The palette starts with them.
    @ObservationIgnored var recent: [String] = []
    @ObservationIgnored private var watches: [Watch] = []
    /// The form over the window, if there is one.
    private(set) var form: Form?

    // Things only a view can do. Each view sets its own.
    @ObservationIgnored var focusSearch: @MainActor () -> Void = {}
    @ObservationIgnored var showGroups: @MainActor () -> Void = {}
    /// The paper of the row that the keyboard is at in the catalogue.
    @ObservationIgnored var chosenPaper: @MainActor () -> String? = { nil }
    @ObservationIgnored var pickPDF: @MainActor () async -> URL? = { nil }
    @ObservationIgnored var chooseFolder: @MainActor () -> Void = {}
    @ObservationIgnored var editSettings: @MainActor () async -> Void = {}

    // Other programs, which no test may start.
    /// Gives what the user has to be told, if anything.
    @ObservationIgnored var openInEditor: @MainActor (URL) async -> String? = { _ in nil }
    @ObservationIgnored var reveal: @MainActor (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    @ObservationIgnored var browse: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var pasteboard = NSPasteboard.general

    init(workspace: Workspace) {
        keys = KeyMap(commands: workspace.registry.commands, views: workspace.registry.views, user: [])
        openInEditor = { [weak workspace] in await Outside.edit($0, with: workspace?.configuration[AppSettings.editor] ?? "") }
        watches = [
            Watch { [weak self, weak workspace] in
                if let self, let key = workspace?.shown?.paper { recent = Array(([key] + recent.filter { $0 != key }).prefix(12)) }
            },
            Watch { [weak workspace] in workspace.map(Self.followPDFs) },
            // Again whenever something in the paper's folder changed, as another file may have taken
            // the place of the PDF.
            Watch { [weak workspace, pageCounts] in
                guard let workspace, let key = workspace.shown?.paper, let part = workspace.shownPart else { return }
                let store = workspace.store
                Task { await pageCounts.look(at: store.url(of: part, in: key)) }
            },
        ]
    }

    /// A tab goes on to another PDF when its own was removed, and shows the first that a paper gets.
    private static func followPDFs(in workspace: Workspace) {
        for (place, tab) in workspace.tabs.enumerated() {
            guard let paper = tab.paper.flatMap(workspace.catalogue.paper), paper.part(tab.part) == nil, tab.part != paper.parts.first?.id
            else { continue }
            workspace.tabs[place].part = paper.parts.first?.id
        }
    }

    // MARK: Forms

    /// One at a time: the one that is there has things in it that the user has not finished.
    func show(_ form: Form, in workspace: Workspace) {
        guard self.form == nil else { return form.stop() }
        palette.close()
        form.closed = { [weak self, weak form, weak workspace] in
            guard let self, self.form === form else { return }
            self.form = nil
            workspace?.endWait()
        }
        if form.isAtText { workspace.expectText() } else { workspace.endWait() }
        self.form = form
    }

    /// Not over a form, which would lose the keyboard to it.
    func offer(_ choices: Choices, in workspace: Workspace) {
        if form == nil { palette.offer(choices, in: workspace) }
    }

    /// Lets a form come to its end that is doing something.
    /// - Returns: that form.
    func formIsDone() async -> Form? {
        var working: Form?
        while let form, form.isWorking {
            working = form
            form.finishEarly()
            try? await Task.sleep(for: .milliseconds(20))
        }
        return working
    }

    /// - Parameter asked: the form that was doing something a moment ago.
    /// - Returns: what the user would lose with the form that is there now.
    func unfinished(after asked: Form?) -> String? {
        guard let form else { return nil }
        // It was asked for, and did not happen.
        if form === asked, let problem = form.problem { return "“\(form.title)” is not done. \(problem)" }
        return form.unfinished.map { "“\(form.title)” is still open, with \($0)." }
    }

    /// Whatever is in it is lost, as the window goes.
    func dropForm() {
        form?.stop()
        form = nil
    }

    static func of(_ workspace: Workspace) -> Shell { workspace.state(Shell.init(workspace:)) }

    var visibleProblems: [String] { problems.filter { !dismissed.contains($0) } }
}
