import Kit
import Library
import PDFKit

/// The PDF's own outline, to go to a section by its name.
extension ReaderController {
    static let noSections = "This PDF has no outline, so there are no sections to choose from."

    func chooseSection() {
        guard let pdf else { return }
        if pdf.sections?.isEmpty == true { return tell(Self.noSections) }
        workspace.offer(
            Choices(heading: "Sections", prompt: "Go to a section of this PDF", none: Self.noSections) {
                await pdf.readSections().map { Choice($0.title, level: $0.level, note: "\($0.place.page + 1)") }
            } choose: { [weak self] number in
                guard let self, self.pdf === pdf, let place = pdf.sections?[number].place else { return }
                goToHeading(place)
            })
    }

    /// To where a link or a section leads, which then stands a little below the top of the window.
    func goToHeading(_ place: PagePosition) { go(to: place, room: place.y == nil ? 0 : 24) }
}
