import Foundation

/// The highlights of a PDF that is removed, in words that can be read without the app.
enum HighlightCopy {
    static func fileName(of part: PDFPart, in key: String) -> String { "\(key) \(part.id) highlights.md" }

    /// - Returns: nil when the PDF has none.
    static func text(of part: PDFPart, in paper: Paper) -> String? {
        let own = Dictionary(paper.highlights.filter { $0.part == part.id }.map { ($0.id, $0) }) { $1 }
        guard !own.isEmpty else { return nil }
        var pieces = [
            "# Highlights of “\(part.label)”",
            [paper.reference.title, "@\(paper.id)", part.file].filter { !$0.isEmpty }.joined(separator: ", "),
        ]
        for highlight in paper.readingOrder.compactMap({ own[$0] }) {
            let page = "Page \(highlight.page + 1)" + (highlight.notFound == true ? " of an earlier PDF" : "")
            let words = highlight.text.isEmpty ? "(a drawn area, without text)" : highlight.text
            pieces.append("\(page), \(highlight.colourName)")
            pieces.append(
                words.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { "> \($0)" }.joined(separator: "\n"))
            if let thought = paper.thoughts[highlight.id] { pieces.append(thought) }
        }
        return pieces.joined(separator: "\n\n") + "\n"
    }
}

extension Highlight {
    private static let colourNames = ["yellow", "green", "blue", "pink", "purple", "red"]
    public var colourName: String {
        Self.colourNames.indices.contains(colour - 1) ? Self.colourNames[colour - 1] : Self.colourNames[0]
    }
}
