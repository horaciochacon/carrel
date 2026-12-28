import AppKit
import Kit
import Support
import Testing

@testable import App

/// How long the interface was busy with it, in milliseconds.
@MainActor private func time(_ work: () async throws -> Void) async rethrows -> Double {
    let start = ContinuousClock.now
    try await work()
    return (ContinuousClock.now - start) / .milliseconds(1)
}

/// The limit is for the app as it is built. A debug build takes several times as long to rank and
/// to draw, and there this only finds what went badly wrong.
@MainActor private func check(_ name: String, _ times: [Double], limit: Double) {
    let sorted = times.sorted()
    let high = sorted[Int((Double(times.count) * 0.95).rounded(.up)) - 1]
    let shown = [sorted[sorted.count / 2], high, sorted[sorted.count - 1]].map { ($0 * 10).rounded() / 10 }
    print("\(name), ms of \(times.count): middle \(shown[0]), 95th percentile \(shown[1]), longest \(shown[2])")
    #if DEBUG
        #expect(high < limit * 10, "\(name)")
    #else
        #expect(high < limit, "\(name)")
    #endif
}

extension AppTests {
    @Test(.timed) func aLargeLibraryIsQuick() async throws {
        let room = try await Room(papers: 2000, highlights: 20)
        #expect(room.work.catalogue.papers.count == 2001)
        #expect(room.work.catalogue.papers.reduce(0) { $0 + $1.highlights.count } == 40_000)
        // Someone who has just opened the app looks at it for a moment.
        try await Task.sleep(for: .milliseconds(500))
        func draw() { room.window.window.contentView?.layoutSubtreeIfNeeded() }
        let words = ["climate river", "author12", "zebra", "health 1994"]

        var firsts: [Double] = []
        var times: [Double] = []
        for word in words {
            room.press("F", [.command, .shift])
            for (number, letter) in word.enumerated() {
                let time = await time {
                    room.press(String(letter))
                    draw()
                }
                if number == 0 { firsts.append(time) }
                times.append(time)
            }
            #expect(room.shell.query == word)
            room.shell.query = ""
            room.window.catchUp()
            draw()
        }
        print("first letters of a search: \(firsts)")
        check("search", times, limit: 50)

        times = []
        firsts = []
        for word in words {
            firsts.append(
                await time {
                    room.window.run("palette")
                    draw()
                })
            #expect(await room.eventually { room.window.window.firstResponder is NSTextView && room.shell.palette.isOpen })
            try await room.settle()
            for letter in word {
                times.append(
                    await time {
                        room.press(String(letter))
                        #expect(await eventually(every: .zero) { room.shell.palette.isUpToDate })
                        draw()
                    })
            }
            #expect(room.shell.palette.query == word)
            room.shell.palette.close()
            try await room.settle()
        }
        check("palette to open", firsts, limit: 50)
        check("palette", times, limit: 50)

        for number in 0..<6 { room.open(number) }
        try await room.settle()
        times = []
        for _ in 0..<40 {
            times.append(
                await time {
                    room.window.run("next-tab")
                    draw()
                })
            try await Task.sleep(for: .milliseconds(20))
        }
        check("tab", times, limit: 50)

        // Every frame of a fast scroll brings a screenful of new rows.
        let table = try #require(room.views(CatalogueTable.self).first)
        let scroll = try #require(table.enclosingScrollView)
        let picture = try #require(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
        var seen: Set<Int> = []
        times = []
        for step in 1...40 {
            times.append(
                await time {
                    table.scroll(NSPoint(x: 0, y: CGFloat(step) * scroll.bounds.height))
                    scroll.layoutSubtreeIfNeeded()
                    scroll.cacheDisplay(in: scroll.bounds, to: picture)
                    seen.insert(table.rows(in: table.visibleRect).location)
                })
        }
        #expect(seen.count == 40)
        check("a screenful of the catalogue", times, limit: 16)
    }

    @Test(.timed) func aPaperOpensAtOnce() async throws {
        let room = try await Room(papers: 4, highlights: 300)
        var times: [Double] = []
        for round in 0..<20 {
            times.append(await time { room.open(round % 4) })
            try await Task.sleep(for: .milliseconds(10))
        }
        check("paper with 300 highlights", times, limit: 50)
    }
}
