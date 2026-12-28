import Foundation
import Library
import Support
import Testing

@testable import App

/// Gives each answer when the test says so, and does not listen when it is told to stop.
@MainActor private final class Oracle {
    private var waiting: [(question: String, answer: CheckedContinuation<String, any Error>)] = []
    var heard: [String] = []
    private(set) lazy var lookup = Lookup<String, String> { [weak self] question in
        try await withCheckedThrowingContinuation { self?.waiting.append((question, $0)) }
    } answered: { [weak self] question, answer in
        self?.heard.append("\(question): \((try? answer.get()) ?? "failed")")
    }

    func ask(_ question: String) async {
        let count = waiting.count
        lookup.ask(question)
        #expect(await eventually(every: .zero) { waiting.count > count })
    }

    /// Answers the question that was asked as the given one, counted from 0.
    func answer(_ number: Int, with result: Result<String, any Error>? = nil) async {
        let (question, answer) = waiting[number]
        answer.resume(with: result ?? .success(question.uppercased()))
        for _ in 0..<50 { await Task.yield() }
    }
}

extension AppTests {
    @Test func anAnswerComesWithItsQuestion() async {
        let oracle = Oracle()
        #expect(oracle.lookup.question == nil)
        await oracle.ask("a")
        #expect(oracle.lookup.question == "a")
        await oracle.answer(0)
        #expect(oracle.heard == ["a: A"] && oracle.lookup.question == nil)
        await oracle.ask("b")
        await oracle.answer(1, with: .failure(URLError(.timedOut)))
        #expect(oracle.heard == ["a: A", "b: failed"] && oracle.lookup.question == nil)
    }

    /// The first one's answer comes before, or after, that of the second.
    @Test(arguments: [[0, 1], [1, 0]]) func onlyTheLastQuestionIsAnswered(order: [Int]) async {
        let oracle = Oracle()
        await oracle.ask("a")
        await oracle.ask("b")
        for number in order {
            await oracle.answer(number)
            #expect(oracle.lookup.question == (number == 0 && order[0] == 0 ? "b" : nil))
        }
        #expect(oracle.heard == ["b: B"])
    }

    @Test func theSameQuestionAskedAgainWaitsForItsOwnAnswer() async {
        let oracle = Oracle()
        await oracle.ask("a")
        await oracle.ask("a")
        await oracle.answer(0, with: .success("old"))
        #expect(oracle.heard.isEmpty && oracle.lookup.question == "a")
        await oracle.answer(1, with: .success("new"))
        #expect(oracle.heard == ["a: new"])
    }

    @Test func nothingIsHeardAfterTheEnd() async {
        let oracle = Oracle()
        await oracle.ask("a")
        oracle.lookup.stop()
        #expect(oracle.lookup.question == nil)
        await oracle.answer(0)
        #expect(oracle.heard.isEmpty)
    }

    @Test func detailsKeepWhatTheUserTyped() {
        func paper(_ title: String, _ author: String, _ year: String) -> Reference {
            Reference(type: "article", key: "k", fields: ["title": title, "author": author, "date": year])
        }
        var details = PaperDetails()
        details.write("Mine", in: .title)
        #expect(details.fill(paper("Heat", "Lee, Ana", "2021"), from: "doi") == nil, "typed for this very paper")
        #expect(details.typed == .init(title: "Mine", authors: "Lee, Ana", year: "2021"))
        details.write("Lee, Ana; Kim, Bo", in: .authors)
        details.clear()
        #expect(details.typed == .init(title: "Mine", authors: "Lee, Ana; Kim, Bo") && details.found == nil)
        let words = details.fill(paper("Rain", "Roe, Kit", "2019"), from: "doi")
        #expect(words?.contains("title and authors are") == true && words?.contains("“Rain”") == true)
        #expect(details.typed.year == "2019")
        // The same as what was found is nobody's edit.
        details.write("Rain", in: .title)
        details.write("Roe, Kit", in: .authors)
        details.clear()
        #expect(details.typed == .init())
    }

    /// It never came, as when the library's folder is out of reach.
    @Test func nobodyWaitsForEver() async throws {
        let room = try await Room()
        let start = ContinuousClock.now
        #expect(await !room.work.arrives(within: .milliseconds(100)) { false })
        #expect(ContinuousClock.now - start < .seconds(isOnSharedMac ? 20 : 2))
        #expect(await room.work.arrives { true })
    }
}
