import Design
import Kit
import Observation
import SwiftUI

/// Asks before something goes to the Trash, and says how much goes with it. It starts on Cancel, so
/// that no key pressed without thinking removes anything.
@MainActor @Observable final class Question: Form {
    /// What is there to lose.
    struct Amount: Equatable, Sendable { var pdfs = 0, highlights = 0, thoughts = 0 }

    private var amount: Amount
    @ObservationIgnored private let say: @MainActor (Amount) -> [String]
    @ObservationIgnored private let count: @MainActor () async -> Amount?
    @ObservationIgnored private let act: @MainActor () async throws -> Void

    /// - Parameters:
    ///   - count: what the files have now; nil when there is nothing to remove any more.
    ///   - say: the words for it.
    init(
        _ title: String, in workspace: Workspace, amount: Amount, count: @escaping @MainActor () async -> Amount?,
        say: @escaping @MainActor (Amount) -> [String], act: @escaping @MainActor () async throws -> Void
    ) {
        (self.amount, self.count, self.say, self.act) = (amount, count, say, act)
        super.init(title, in: workspace)
        begin()
        // Words that are still on their way to the file count too.
        Task { [weak self] in
            try? await workspace.settle()
            guard let now = await count(), let self, !isWorking, problem == nil else { return }
            self.amount = now
        }
    }

    var words: [String] { say(amount) }

    override var isCareful: Bool { true }
    override var mainTitle: String { "Move to Trash" }
    override var content: AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                ForEach(words, id: \.self) {
                    Text($0).type(.ui).foregroundStyle(Color.theme(Theme.ink)).fixedSize(horizontal: false, vertical: true)
                }
            })
    }

    override func submit() {
        work { [self] in
            try await workspace.settle()
            if let now = await count(), now != amount {
                amount = now
                throw Refusal("Something was changed meanwhile. Look at the numbers again.")
            }
            try await act()
        }
    }
}
