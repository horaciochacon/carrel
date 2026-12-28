import Foundation

/// What `--measure` printed, against a full list of what it has to print. A step that was left out, or
/// was not timed as often as it should be, must not pass for a quick one.
struct SpeedReport {
    struct Expected {
        let name: String
        /// Of the median; nil when it is only reported.
        let limit: Double?
        let count: Int
        /// Only doing nothing may take nothing.
        var mayBeZero = false
    }

    private(set) var times: [String: [Double]] = [:]
    /// Lines that are not a name, a tab and numbers.
    private(set) var unreadable: [String] = []

    /// - Parameter names: what to call each paper instead of its key.
    mutating func read(_ lines: [String], calling names: [(key: String, name: String)] = []) {
        for line in lines {
            // With the empty part too, which is a measure without times.
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            let words = parts.last?.split(separator: " ") ?? []
            let numbers = words.compactMap { Double($0) }
            guard parts.count == 2, !parts[0].isEmpty, numbers.count == words.count else {
                unreadable.append(line)
                continue
            }
            let name = names.reduce(String(parts[0])) { $0.replacing($1.key, with: "(\($1.name))") }
            times[name, default: []] += numbers
        }
    }

    static func median(_ times: [Double]) -> Double? {
        let sorted = times.sorted()
        return sorted.isEmpty ? nil : (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    /// Everything that is not as it should be, in words.
    func problems(_ expected: [Expected]) -> [String] {
        var problems = unreadable.map { "This line cannot be read: \($0)" }
        let known = Set(expected.map(\.name))
        problems += times.keys.filter { !known.contains($0) }.sorted().map { "“\($0)” is not in the list, so it has no limit." }
        for measure in expected {
            let times = times[measure.name] ?? []
            if times.count != measure.count { problems.append("“\(measure.name)” was timed \(times.count) times, not \(measure.count).") }
            if times.contains(where: { !$0.isFinite || $0 < 0 || ($0 == 0 && !measure.mayBeZero) }) {
                problems.append("“\(measure.name)” has a time that cannot be.")
            }
            if let limit = measure.limit, let median = Self.median(times), !(median < limit) {
                problems.append("“\(measure.name)” took \(String(format: "%.1f", median)). The limit is \(String(format: "%g", limit)).")
            }
        }
        return problems
    }
}
