import Foundation
import Kit
import Library
import PDFKit
import Support
import Testing

@testable import Reader

private func sections(_ data: Data) throws -> [Section] { Section.all(of: try #require(PDFDocument(data: data))) }

private func pages(_ count: Int) throws -> Data { try SamplePDF.make(pages: count) { "Page \($0)" } }

private let nested = [
    SampleSection("1 Introduction", page: 0, y: 700),
    SampleSection(
        "2 Methods", page: 1,
        inside: [
            SampleSection("2.1 Data", page: 1, y: 400, inside: [SampleSection("Census", page: 2)]),
            SampleSection("2.2\n  Model", page: 2),
        ]),
    SampleSection("3 Results", page: 3),
]

@Suite struct SectionsTests {
    @Test func nestedSectionsKeepTheirOrderAndLevel() throws {
        let all = try sections(SamplePDF.outlined(pages(4), nested))
        #expect(all.map(\.title) == ["1 Introduction", "2 Methods", "2.1 Data", "Census", "2.2 Model", "3 Results"])
        #expect(all.map(\.level) == [0, 0, 1, 2, 1, 0])
        #expect(all.map(\.place.page) == [0, 1, 1, 2, 2, 3])
        #expect(all.map(\.place.y) == [700, nil, 400, nil, nil, nil])
    }

    @Test func withoutAnOutlineThereAreNone() async throws {
        #expect(try sections(pages(2)).isEmpty)
        #expect(try sections(SamplePDF.outlined(pages(2), [])).isEmpty)
        #expect(await Section.read(Data("no PDF".utf8)).isEmpty)
    }

    /// A heading that leads nowhere goes where its first section goes. Without any it is no use.
    @Test func sectionsThatLeadNowhere() throws {
        let all = try sections(
            SamplePDF.outlined(
                pages(3),
                [
                    SampleSection("Part I", page: nil, inside: [SampleSection("One", page: 1, y: 300)]),
                    SampleSection("Lost", page: nil, inside: [SampleSection("Lost too", page: nil)]),
                    SampleSection("  ", page: 2),
                ]))
        #expect(all.map(\.title) == ["Part I", "One", "Untitled"])
        #expect(all.map(\.place) == [PagePosition(page: 1, y: 300), PagePosition(page: 1, y: 300), PagePosition(page: 2)])
        #expect(all.map(\.level) == [0, 1, 0])
    }

    /// Written by a program with a mistake, or damaged. It must come to an end, and give what it can.
    @Test(.timeLimit(.minutes(1))) func brokenOutlines() throws {
        let good = "<< /Title (Good) /Parent 5 0 R /Dest [4 0 R /XYZ 0 500 0] >>"
        #expect(try sections(SamplePDF.written(outline: ["<< /First 6 0 R /Last 6 0 R /Count 1 >>", good])).map(\.title) == ["Good"])
        // The next one is itself.
        let circle = "<< /Title (Good) /Parent 5 0 R /Next 6 0 R /Dest [4 0 R /XYZ 0 500 0] >>"
        #expect(try sections(SamplePDF.written(outline: ["<< /First 6 0 R /Last 6 0 R /Count 1 >>", circle])).count <= Section.most)
        // Its own first child.
        let inside = "<< /Title (Good) /Parent 5 0 R /First 6 0 R /Last 6 0 R /Count 1 /Dest [4 0 R /Fit] >>"
        #expect(try sections(SamplePDF.written(outline: ["<< /First 6 0 R /Last 6 0 R /Count 1 >>", inside])).count <= Section.most)
        // Objects that are not there, a page that is not there, and a height off the page.
        #expect(try sections(SamplePDF.written(outline: ["<< /First 99 0 R /Last 99 0 R /Count 5 >>"])).isEmpty)
        let gone = "<< /Title (Gone) /Parent 5 0 R /Dest [98 0 R /Fit] >>"
        #expect(try sections(SamplePDF.written(outline: ["<< /First 6 0 R /Last 6 0 R /Count 1 >>", gone])).isEmpty)
        let high = "<< /Title (High) /Parent 5 0 R /Dest [4 0 R /XYZ 0 90000 0] >>"
        #expect(
            try sections(SamplePDF.written(outline: ["<< /First 6 0 R /Last 6 0 R /Count 1 >>", high])).map(\.place) == [
                PagePosition(page: 1)
            ])
    }

    @Test(.timed) func aLongOutlineIsReadInTime() throws {
        let many = (0..<300).map { (part: Int) in
            SampleSection(
                "Part \(part)", page: part,
                inside: (0..<9).map { (number: Int) in SampleSection("Section \(part).\(number)", page: part, y: 600) })
        }
        let data = try SamplePDF.outlined(pages(340), many)
        var all: [Section] = []
        let time = try ContinuousClock().measure { all = try sections(data) }
        print("3000 sections in 340 pages: \(time)")
        #expect(all.count == 3000 && time < .seconds(5))
    }
}

// MARK: The command

extension ReaderControllerTests {
    @Test func goToSectionAndBack() async throws {
        let desk = try await Desk(pdf: SamplePDF.outlined(SamplePDF.make(pages: 4) { Desk.pages(4)[$0] }, nested))
        var offered: Choices?
        desk.work.offer = { offered = $0 }
        desk.press("j")
        let before = try #require(desk.view.position())
        desk.press("go")
        let choices = try #require(offered)
        let list = await choices.list()
        #expect(list.map(\.title) == ["1 Introduction", "2 Methods", "2.1 Data", "Census", "2.2 Model", "3 Results"])
        #expect(list.map(\.level) == [0, 0, 1, 2, 1, 0])
        #expect(list.map(\.note) == ["1", "2", "2", "3", "3", "4"])

        choices.choose(3)
        #expect(desk.page == 2)
        desk.press("<C-o>")
        #expect(desk.view.position()?.isSame(as: before) == true)
        // With a height, the heading stands a little below the top of the window.
        choices.choose(2)
        let place = try #require(desk.pdf?.document.page(at: 1))
        let top = desk.view.convert(CGPoint(x: 0, y: 400), from: place).y
        #expect(abs(desk.view.bounds.maxY - top - 24) < 2)
    }

    /// A scan is known as one before a long outline has been read, and nothing holds a closed PDF.
    @Test func aSlowOutlineHoldsUpNothing() async throws {
        ReadingPDF.outlinePause = .seconds(4)
        defer { ReadingPDF.outlinePause = .zero }
        let desk = try await Desk(pdf: SamplePDF.withoutText())
        #expect(await desk.eventually(within: .seconds(isOnSharedMac ? 20 : 2)) { desk.reader.shownHint == ReaderController.scanText })
        #expect(desk.pdf?.sections == nil)
        weak let pdf = desk.pdf
        desk.reader.leave()
        desk.pdfs.forget(desk.file)
        #expect(await desk.eventually(within: .seconds(isOnSharedMac ? 20 : 1)) { pdf == nil })
    }

    @Test func withoutAnOutlineTheReaderSaysSo() async throws {
        let desk = try await Desk()
        var isOffered = false
        desk.work.offer = { _ in isOffered = true }
        // Known soon after the PDF is there, so nothing has to open.
        #expect(await desk.eventually { desk.pdf?.sections != nil })
        desk.press("go")
        #expect(!isOffered)
        #expect(desk.reader.shownHint == ReaderController.noSections)
    }
}
