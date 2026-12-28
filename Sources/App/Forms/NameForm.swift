import Kit
import Observation
import SwiftUI

/// One line, such as the name of a PDF.
@MainActor @Observable final class NameForm: Form {
    var text: String
    private let words: String
    private let name: String
    private let was: String
    @ObservationIgnored private let act: @MainActor (String) async throws -> Void

    init(
        _ title: String, _ words: String, name: String, text: String, in workspace: Workspace,
        act: @escaping @MainActor (String) async throws -> Void
    ) {
        (self.words, self.name, self.text, self.was, self.act) = (words, name, text, text, act)
        super.init(title, in: workspace)
        begin()
    }

    override var stops: [Stop] { [.text("name")] }
    override var mainTitle: String { "Rename" }
    override var canSubmit: Bool { !isWorking && !text.allSatisfy(\.isWhitespace) }
    override var unfinished: String? { text == was ? nil : "“\(text)”" }
    override var content: AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 10) {
                FormNote(words)
                FormRow(name: name) { FormField(form: self, stop: "name", name: name, text: self.text) { self.text = $0 } }
            })
    }

    override func submit() {
        let text = text
        work { [act] in try await act(text) }
    }
}
