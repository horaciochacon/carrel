import Kit
import Library
import Observation
import SwiftUI

/// Another citation key. It shows what will change before anything does.
@MainActor @Observable final class RenameKey: Form {
    private let key: String
    private(set) var text: String
    /// How many links change, for the key it was counted for.
    private var counted: (key: String, links: Int)?
    @ObservationIgnored private var counting: Task<Void, Never>?

    init(of key: String, in workspace: Workspace) {
        self.key = key
        text = key
        super.init("Rename Citation Key", in: workspace)
        begin()
    }

    override var stops: [Stop] { [.text("key")] }
    override var mainTitle: String { "Rename" }
    private var new: String { text.trimmingCharacters(in: .whitespaces) }
    /// nil until it is known, or when the key cannot be used.
    var links: Int? { counted?.key == new ? counted?.links : nil }
    override var canSubmit: Bool { !isWorking && links != nil && new != key }
    override var unfinished: String? { new == key ? nil : "“\(new)”" }

    func write(_ text: String) {
        self.text = text
        problem = nil
        counting?.cancel()
        let new = new
        guard !new.isEmpty, new != key else { return }
        counting = Task { [weak self, key, store = workspace.store] in
            // Not for every letter, as it reads all notes.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            do {
                let links = try await store.linkCount(renaming: key, to: new)
                if !Task.isCancelled { self?.counted = (new, links) }
            } catch {
                if !Task.isCancelled { self?.problem = error.localizedDescription }
            }
        }
    }

    override func stop() { counting?.cancel() }

    override var content: AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 10) {
                FormNote("“\(workspace.catalogue.title(key))”")
                FormRow(name: "Key") { FormField(form: self, stop: "key", name: "Citation key", text: self.text) { self.write($0) } }
                FormNote(outcome).padding(.leading, 78)
            })
    }

    var outcome: String {
        guard new != key, let links else { return "Links to this paper in your notes change with it." }
        // The line of its own note that names the paper is among them, so it is not only links.
        let what =
            links == 0
            ? "No note names this paper."
            : links == 1 ? "1 mention in your notes will change." : "\(links) mentions in your notes will change."
        return what + " Manuscripts that cite @\(key) are not changed."
    }

    override func submit() {
        let (new, links) = (new, links)
        work { [self, key, workspace] in
            try await workspace.settle()
            let now = try await workspace.store.linkCount(renaming: key, to: new)
            guard now == links else {
                counted = (new, now)
                throw Refusal("Your notes were changed meanwhile. Look at the number again.")
            }
            let fetching = Shell.of(workspace).fetch.state(of: key)
            _ = try await workspace.store.rename(key, to: new)
            guard await workspace.arrives({ workspace.catalogue.paper(new) != nil }) else {
                workspace.notice = "The paper is now @\(new), but the list has not caught up. Open it again when it has."
                return
            }
            workspace.follow(key, to: new)
            let shell = Shell.of(workspace)
            shell.fetch.follow(key, to: new, from: fetching, in: workspace)
            shell.recent = shell.recent.map { $0 == key ? new : $0 }
            // They are about a paper that has another name now.
            workspace.forgetUndo(of: key)
        }
    }
}
