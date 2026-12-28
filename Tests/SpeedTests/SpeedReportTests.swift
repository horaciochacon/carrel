import Foundation
import Testing

/// The check itself, with output as a faulty app might print it.
@Suite struct SpeedReportTests {
    private static let expected = [
        SpeedReport.Expected(name: "switch tab", limit: 50, count: 3),
        SpeedReport.Expected(name: "switch PDF", limit: 50, count: 2),
        SpeedReport.Expected(name: "processor at rest in percent", limit: 0.5, count: 1, mayBeZero: true),
        SpeedReport.Expected(name: "memory", limit: nil, count: 1),
    ]
    private static let good = ["switch tab\t20 60 30", "switch PDF\t10 11", "processor at rest in percent\t0.00", "memory\t900"]

    private func problems(_ lines: [String]) -> [String] {
        var report = SpeedReport()
        report.read(lines)
        return report.problems(Self.expected)
    }

    @Test func aFullReportHasNoProblems() { #expect(problems(Self.good) == []) }

    @Test(
        arguments: [
            // Without its times, without its line, and with too few.
            (0, "switch tab\t", "timed 0 times"), (0, nil, "timed 0 times"), (0, "switch tab\t20", "timed 1 times"),
            // One name that begins like another does not stand in for it.
            (0, "switch tab again\t20 60 30", "timed 0 times"),
            (0, "switch tab\t20 0 30", "cannot be"), (0, "switch tab\t20 nan 30", "cannot be"),
            (0, "switch tab\t20 x 30", "cannot be read"),
            (0, "switch tab", "cannot be read"), (0, "switch tab\t51 60 30", "limit is 50"),
            (2, "processor at rest in percent\t2.50", "limit is 0.5"),
        ] as [(Int, String?, String)])
    func aFaultyLineIsAProblem(place: Int, line: String?, problem: String) {
        var lines = Self.good
        if let line { lines[place] = line } else { lines.remove(at: place) }
        #expect(problems(lines).contains { $0.contains(problem) })
    }

    @Test func aMeasureThatNobodyExpectsIsAProblem() {
        #expect(problems(Self.good + ["switch window\t10"]).contains { $0.contains("not in the list") })
    }

    @Test func papersGetTheirNamesAndRunsAddUp() {
        var report = SpeedReport()
        for _ in 0..<2 { report.read(["open author1\t5"], calling: [("author1", "small")]) }
        #expect(report.times == ["open (small)": [5, 5]])
    }
}
