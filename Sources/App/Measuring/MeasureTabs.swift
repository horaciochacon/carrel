import Foundation
import Kit
import Library
import Reader

/// Going from tab to tab, with ten of them open and with more than the app keeps in memory.
extension Measure {
    static let tabCount = 10

    /// The papers in the ten tabs.
    private func tabKeys() throws -> [String] {
        let others = work.catalogue.papers.filter { !$0.parts.isEmpty }.map(\.id)
        let chosen = options.tabs.isEmpty ? options.papers : options.tabs
        var keys: [String] = []
        for key in chosen + others where keys.count < Self.tabCount && !keys.contains(key) { keys.append(key) }
        guard keys.count == Self.tabCount else { throw Failure("Ten papers with a PDF are needed to measure ten tabs.") }
        return keys
    }

    /// Ten tabs as the app brings them back when it starts: none has been looked at.
    private func bringTabs() async throws -> [String] {
        closeAll()
        let keys = try tabKeys()
        work.tabs = keys.map { WorkspaceTab(paper: $0, part: work.catalogue.paper($0)?.parts.first?.id) }
        try await show(keys[0])
        work.focus = .reader
        return keys
    }

    func switchTabs() async throws {
        let keys = try await bringTabs()
        try await pause(700)
        var times: [Double] = []
        for _ in 1..<keys.count {
            times.append(try await turn("gt"))
            // As long as a look at the page takes at least.
            try await pause(700)
        }
        say("switch tab, first time after a launch", times)
        times = []
        for _ in 0..<40 {
            times.append(try await turn("gt"))
            try await pause(20)
        }
        say("switch tab", times)
        times = []
        // Never to the next one: 1, 4, 7, 10, 3 and so on.
        for number in 1...40 {
            times.append(try await turn("\(number * 3 % keys.count + 1)gt"))
            try await pause(20)
        }
        say("jump to a tab", times)
        try await goBack(keys)
    }

    /// Opens so many more papers that the ten are no longer kept, then goes to each of them again.
    private func goBack(_ keys: [String]) async throws {
        let name = "go back to a tab put away"
        let others = work.catalogue.papers.filter { !keys.contains($0.id) && !$0.parts.isEmpty }.prefix(40).map(\.id)
        for other in others { try await show(other) }
        // In the middle of the others, so that none of the ten is next to it and read ahead.
        guard others.count > 2, !isKept(keys[0]) else { return miss(name, "all PDFs of the library fit into memory.") }
        var times: [Double] = []
        for number in keys.indices {
            try await show(others[others.count / 2])
            try await pause(700)
            let key = keys[number * 3 % keys.count]
            guard !isKept(key) else { throw Failure("\(key) was still in memory, so going back to it cannot be timed.") }
            times.append(try await open(key))
        }
        say(name, times)
    }

    private func isKept(_ key: String) -> Bool {
        guard let part = work.catalogue.paper(key)?.parts.first else { return false }
        return ReaderFeature.keeps(work.store.url(of: part, in: key), in: work)
    }

    /// The memory with ten tabs, all looked at, and with some sixty, of which it keeps what fits.
    func fillTabs() async throws {
        let keys = try await bringTabs()
        for _ in keys {
            _ = try await turn("gt")
            try await pause(300)
        }
        try await calmDown()
        say("memory with ten tabs in MB", [Usage.memory])
        for paper in work.catalogue.papers.prefix(60) where !keys.contains(paper.id) && !paper.parts.isEmpty { try await show(paper.id) }
        for key in keys { try await show(key) }
        try await calmDown()
        say("memory with many tabs in MB", [Usage.memory])
    }

    /// Keys as the user types them; the last one counts.
    private func turn(_ keys: String) async throws -> Double {
        keys.dropLast().forEach(press)
        guard let last = keys.last else { return 0 }
        return try await showOther("tab") { self.press(last) }
    }
}
