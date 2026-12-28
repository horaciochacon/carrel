import Library
import Sources

extension Paper {
    /// Whether it has more than appendices, if only a draft.
    var hasMainText: Bool { mainText != nil }
    var mainText: PDFPart? { parts.first { !$0.isAppendix } }
    var hasAppendix: Bool { parts.contains(where: \.isAppendix) }
    /// Whether it has the paper as it was published, as far as the names tell.
    var hasPublishedText: Bool { parts.contains { !$0.isAppendix && !$0.isDraft } }

    /// The name, or with a number after it if another PDF has it.
    func freeLabel(_ name: String) -> String {
        let labels = Set(parts.map { $0.label.lowercased() })
        var (label, number) = (name, 2)
        while labels.contains(label.lowercased()) {
            (label, number) = (name.last?.isNumber == true ? "\(name) (\(number))" : "\(name) \(number)", number + 1)
        }
        return label
    }
}

extension PDFPart {
    /// By the name that the user sees and may change.
    fileprivate var isAppendix: Bool {
        !label.lowercased().contains("main text") && label.lowercased().contains(/appendi|supplement|additional file|^s\d/)
    }
    fileprivate var isDraft: Bool {
        [OpenPapers.File.Kind.preprint, .manuscript, .copy].contains { label.caseInsensitiveCompare($0.label) == .orderedSame }
    }
}
