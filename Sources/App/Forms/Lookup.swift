import Observation

/// Asks one question at a time. An answer comes with the question it is for, and one that is late,
/// because another was asked or nobody wants it any more, is not heard.
@MainActor @Observable final class Lookup<Question: Equatable & Sendable, Answer: Sendable> {
    private struct Asked {
        let question: Question
        /// The same question can be asked again.
        let number: Int
        let task: Task<Void, Never>
    }

    private var asked: Asked?
    @ObservationIgnored private var count = 0
    @ObservationIgnored private let find: @MainActor (Question) async throws -> Answer
    @ObservationIgnored private let answered: @MainActor (Question, Result<Answer, any Error>) -> Void

    init(
        _ find: @escaping @MainActor (Question) async throws -> Answer,
        answered: @escaping @MainActor (Question, Result<Answer, any Error>) -> Void
    ) {
        self.find = find
        self.answered = answered
    }

    isolated deinit { asked?.task.cancel() }

    /// What is being asked now.
    var question: Question? { asked?.question }

    func ask(_ question: Question) {
        stop()
        count += 1
        let number = count
        let task = Task { [weak self, find] in
            let answer: Result<Answer, any Error>
            do { answer = .success(try await find(question)) } catch { answer = .failure(error) }
            // Not everybody who is asked listens when told to stop.
            guard let self, asked?.number == number else { return }
            asked = nil
            answered(question, answer)
        }
        asked = Asked(question: question, number: number, task: task)
    }

    func stop() {
        asked?.task.cancel()
        asked = nil
    }
}
