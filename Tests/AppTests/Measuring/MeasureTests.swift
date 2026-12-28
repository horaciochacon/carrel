import AppKit
import Library
import PDFKit
import Testing

@testable import App

/// What makes the app quick, and the tools that time and picture it.
extension AppTests {
    @Test func theCatalogueStaysAsItIsWhenAnotherTabShows() async throws {
        let room = try await Room()
        for number in 0..<3 { room.open(number) }
        try await room.settle()
        let table = try #require(room.views(CatalogueTable.self).first)
        func grounds() -> [CatalogueRowGround] {
            (0..<table.numberOfRows).compactMap { table.rowView(atRow: $0, makeIfNecessary: false) as? CatalogueRowGround }
        }
        let before = grounds()
        #expect(before.count > 3)
        let current = before.firstIndex(where: \.isCurrent)
        room.window.run("next-tab")
        try await room.settle()
        let after = grounds()
        // The same rows, and not new ones that say the same.
        #expect(after.map(ObjectIdentifier.init) == before.map(ObjectIdentifier.init))
        #expect(after.filter(\.isCurrent).count == 1)
        #expect(after.firstIndex(where: \.isCurrent) != current)
    }

    @Test func theFirstPaperOpenedIsChosenInTheCatalogue() async throws {
        let room = try await Room()
        #expect(room.window.catalogue.selectedPaper == nil)
        room.open(1)
        #expect(room.window.catalogue.selectedPaper == room.key(1))
    }

    /// While the main thread makes the window, the library is read on others.
    @Test func theLibraryIsReadWhileTheInterfaceIsBusy() async throws {
        let room = try await Room()
        let remembered = Remembered(MemoryDefaults())
        remembered.library = room.root
        let session = Session(remembered: remembered, settingsFile: nil, features: features, isVisible: false)
        session.readEarly()
        // Held up on purpose: nothing else runs on this thread meanwhile.
        busy(for: 1)
        session.start()
        let workspace = try #require(session.controller?.workspace)
        #expect(await workspace.store.paper(room.key(0)) != nil)
        session.controller?.letGo()
    }

    private func busy(for seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    @Test func aPageCountsAsDrawnOnlyWithItsWords() async throws {
        let room = try await Room(showsPages: true)
        room.open(0)
        let watch = Stopwatch(isVisible: false)
        watch.window = room.window.window
        func pages() -> PDFView? { room.views(PDFView.self).first }
        #expect(await room.eventually { pages() != nil })
        let view = try #require(pages())
        #expect(!view.hasDrawnPages || view.inkOnPages > 0)
        _ = try await watch.end("pages") { view.hasDrawnPages }
        #expect(view.inkOnPages > 0)
    }

    @Test func aPictureOfTheWindowShowsThePage() async throws {
        let room = try await Room(showsPages: true)
        room.open(0)
        #expect(await room.eventually { room.views(PDFView.self).first?.hasDrawnPages == true })
        let view = try #require(room.views(PDFView.self).first)
        let picture = try #require(NSBitmapImageRep(data: Snapshot.picture(of: room.window.window)))
        let place = view.convert(view.bounds, to: nil).insetBy(dx: 60, dy: 60)
        let height = Double(picture.pixelsHigh)
        var dark = 0
        for x in stride(from: place.minX * 2, to: place.maxX * 2, by: 3) {
            for y in stride(from: place.minY * 2, to: place.maxY * 2, by: 3) {
                let colour = picture.colorAt(x: Int(x), y: Int(height - y))?.usingColorSpace(.deviceRGB)
                if let colour, colour.brightnessComponent < 0.4 { dark += 1 }
            }
        }
        #expect(dark > 100)
        // Nothing stays behind on the page.
        #expect(!view.all(NSView.self).contains { "\(type(of: $0))" == "PagePicture" })
    }

    @Test func measuringIsAskedForWithALibrary() {
        #expect(Measure.Options(["Carrel"]) == nil)
        #expect(Measure.Options(["Carrel", "--measure"]) == nil)
        #expect(Measure.Options(["Carrel", "--library", "/x"]) == nil)
        let options = Measure.Options(["Carrel", "--measure", "--library", "/x", "--papers", "a,b", "--rest", "20"])
        #expect(options?.library.path == "/x")
        #expect(options?.papers == ["a", "b"])
        #expect(options?.rest == 20)
        #expect(options?.isVisible == false)
        #expect(options?.only == nil)
        #expect(options?.inside == nil)
        #expect(Measure.Options(["Carrel", "--measure", "--library", "/x", "--only", "tabs"])?.only == .tabs)
    }
}
