import Foundation

/// What the words before a DOI say about whose it is.
enum DOIWords {
    /// It belongs to another work, or to data.
    static func isOther(_ mention: DOI.Mention, in text: String) -> Bool {
        if depositories.contains(where: mention.doi.hasPrefix) { return true }
        let before = before(mention, in: text, 500)
        // What came before a citation of the paper itself is over.
        let after = citing.rest(afterLastIn: before).map(String.init) ?? before
        return others.isFound(in: after.suffix(160)) || relation.isFound(in: after)
    }

    /// It is the paper's own.
    /// - Parameters:
    ///   - isAlone: it is the only DOI on the page that could be the paper's.
    ///   - isListed: it stands after a list of references, whose last one says nothing about it.
    static func isOwn(_ mention: DOI.Mention, in text: String, isAtEdge: Bool, isAlone: Bool, isListed: Bool) -> Bool {
        let before = before(mention, in: text, 400)
        if citing.isFound(in: before) { return true }
        let lines = before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if !isListed, isReference(lines) { return false }
        if named.isFound(in: before) { return true }
        // Several without a word to them are a list.
        guard isAlone else { return false }
        let line = lines.last ?? ""
        let isBare = bare.isFound(in: line)
        if isAtEdge, isBare { return true }
        guard !person.isFound(in: before.suffix(160)) else { return false }
        if isAtEdge { return heading.isFound(in: line) }
        return isBare && lines.dropLast().last.map { imprint.isFound(in: $0) } == true
    }

    static func isPreprints(_ mention: DOI.Mention, in text: String) -> Bool {
        preprintLabel.isFound(in: before(mention, in: text, 200))
            // PDFKit may read what stands before it last.
            || preprintAfter.isFound(in: text[mention.range.upperBound...].prefix(40))
    }

    static func isAfterSupplementTo(_ mention: DOI.Mention, in text: String) -> Bool {
        supplementTo.isFound(in: before(mention, in: text, 1500))
    }

    /// It stands by itself or after "DOI", and not in a list of references.
    static func isLabelled(_ mention: DOI.Mention, in text: String) -> Bool {
        if depositories.contains(where: mention.doi.hasPrefix) { return false }
        let before = before(mention, in: text, 400)
        let lines = before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if citing.isFound(in: before) { return true }
        return !isReference(lines) && (named.isFound(in: before) || bare.isFound(in: lines.last ?? ""))
    }

    private static func before(_ mention: DOI.Mention, in text: String, _ length: Int) -> String {
        String(text[..<mention.range.lowerBound].suffix(length))
    }

    /// Whether the last lines are a reference to a work: a name with initials, and a year or volume.
    private static func isReference(_ lines: [String]) -> Bool {
        let last = lines.suffix(3).joined(separator: "\n")
        return cited.isFound(in: last) && dated.isFound(in: last)
    }

    // MARK: Words

    static let references = Pattern(
        #"^\s*(?:\d+\.?\s*)?(?:references|bibliography|literature cited|works cited|reference list|references and notes|notes and references)\s*:?\s*$"#,
        ignoringCase: true)
    /// In the header that bioRxiv and medRxiv put on every page.
    static let preprint = Pattern(#"\bpreprint\s+doi\b|\bdoi:\s*(?:bio|med)rxiv\s+preprint"#, ignoringCase: true)

    /// How a paper says how to cite it. In a sentence the same words may be about anything.
    private static let citing = Pattern(
        #"(?m)^\W*(?:(?:please|how\s+to|to)\s+)*(?:(?:\w+\s+)?citation(?:\s+for\s+the\s+[^\r\n:]{1,40})?\s*(?::|$)"#
            + #"|cite\s+(?:this|as)\b|cite\s*:|published\s+in\s+final\s+edited\s+form\s+as\b)"#,
        ignoringCase: true)
    private static let address = #"(?:https?:\s?/\s?/)?(?:www\.)?(?:dx\.)?(?:doi\.org/)?\s*$"#
    private static let named = Pattern(
        #"(?:^|[\r\n])\s*\(?(?:article\s*)?(?:doi|digital object identifier)\b\s*[:.]?\s*"# + address, ignoringCase: true)
    private static let bare = Pattern(#"^\s*"# + address, ignoringCase: true)
    /// "bioRxiv preprint doi:", or "Preprint" and a date with "DOI:" below them.
    private static let preprintLabel = Pattern(
        #"\bpreprint\b[^\r\n]{0,40}\s+doi\b\s*[:.]?\s*"# + address, ignoringCase: true)
    private static let preprintAfter = Pattern(#"^\s*doi:\s*(?:bio|med)rxiv\s+preprint"#, ignoringCase: true)
    private static let supplementTo = Pattern(#"\bsupplement\s+to\b"#, ignoringCase: true)
    /// The journal, volume, pages and date at the head or foot of a page.
    private static let heading = Pattern(
        #"\bvol\b|volume|\bissn\b|published|copyright|©|\bpp\.|\d\s*\(\d+\)|\d{4}\s*[;,:]|\d\s*[:,]\s*[a-z]?\d+\s*[-–]\s*[a-z]?\d+"#,
        ignoringCase: true)
    /// What tells the same away from the edges of the page.
    private static let imprint = Pattern(#"\bissn\b|©|\d{4}\s*;\s*\d+"#, ignoringCase: true)
    /// "Xu C,", "Xu, C." or "C. Xu", as in a reference to another paper. "J. Climate" is a journal.
    private static let person = Pattern(#"\b\p{Lu}\p{Ll}+,?\s\p{Lu}{1,3}[.,]|\b[A-IK-Z]\.\s?\p{Lu}\p{Ll}+|\bet al\b"#)
    /// The same, but not "John M. Lee", as the paper's own authors are named.
    private static let cited = Pattern(
        #"\b\p{Lu}\p{Ll}+,?\s\p{Lu}{1,3}[.,]|(?m:^|[,;&]|\band)\s*(?:\d{1,3}\.?\s+)?[A-IK-Z]\.\s?\p{Lu}\p{Ll}+|\bet al\b"#)
    private static let dated = Pattern(#"\b(?:19|20)\d\d\b|\b\d+\s*(?:\(\d+\))?\s*[:,]\s*[a-z]?\d+"#, ignoringCase: true)

    private static let others = Pattern(
        #"see comment|comments? on\b(?! the article)|commentary on\b|\bcorrect(?:ion|s)\b|erratum|corrigendum|retract|refers? to"#
            + #"|repl(?:y|ies) to\b|(?<!view )\blinked (?:to this|(?:research )?(?:article|paper|comment|editorial))|\blinked\s*:"#
            + #"|(?<!view )\brelated (?:research )?(?:article|paper)|published (?:as|version)\b"#
            + #"|published in\b(?! final edited form| print| \d{4})"#
            + #"|(?:the|this|see|to|of) original article|companion"#
            + #"|supplement(?:ary|al)?\s+(?:to|materials?|data|info|files?|tables?|appendix|online)|dataset"#
            // Most manuscripts at PubMed Central say that they are "available in PMC".
            + #"|data (?:is|are)|available (?:at|from|in(?! PMC))\b|deposited|repository|github"#,
        ignoringCase: true)
    /// Those that begin a line name the other work after them, and its title may be long.
    private static let relation = Pattern(
        #"(?m)^\W*(?:supplement\s+to\b|(?:doi\s+of\s+)?(?:the\s+)?original\s+article\s*:|this\s+article\s+comments\s+on\b"#
            + #"|comments?\s+on\b|commentary\s+on\b|(?:in\s+)?reply\s+to\b|linked\s+(?:research\s+)?(?:article|paper)|related\s+(?:research\s+)?(?:article|paper)"#
            + #"|published\s+(?:as|version)\b|published\s+in\s*:|corrigendum|erratum|correction\s+to\b)"#,
        ignoringCase: true)
    /// Zenodo, figshare, Dryad, Dataverse and OSF, where papers keep their data.
    private static let depositories = ["10.5281/", "10.6084/", "10.5061/", "10.7910/", "10.17605/"]
}
