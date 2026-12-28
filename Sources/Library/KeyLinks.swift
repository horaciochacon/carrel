import Foundation

/// The ways a note names a paper: `[[key]]`, `@key`, `carrel://key/`, and paths through its folder.
enum KeyLinks {
    /// A key, part or id as it stands in a `carrel://` link, which a space, slash or bracket would cut.
    static func encoded(_ name: String) -> String {
        name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
    }

    private static let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/()"))

    /// The key with its accents as they are, composed and decomposed. The disk and the notes need
    /// not agree on one, and the user sees no difference.
    static func forms(of key: String) -> [String] {
        var forms = [key]
        for form in [key.precomposedStringWithCanonicalMapping, key.decomposedStringWithCanonicalMapping]
        where !forms.contains(where: { $0.utf8.elementsEqual(form.utf8) }) {
            forms.append(form)
        }
        return forms
    }

    /// Each link counts once, however often its path holds the key. Web addresses and the words
    /// a link is shown as stay as they are.
    static func rename(_ old: String, to new: String, in text: String) -> (text: String, count: Int) {
        let forms = forms(of: old)
        let key = "(?:\(forms.map(NSRegularExpression.escapedPattern).joined(separator: "|")))"
        let encodedKey = "(?:\(forms.map { NSRegularExpression.escapedPattern(for: encoded($0)) }.joined(separator: "|")))"
        // In a table Obsidian writes the bar of a wiki link as `\|`.
        let wikiTargets = ranges(#"\[\[([^\[\]|#\r\n]+?)(?=\\?\||#|\]\])"#, in: text)
        let pathTargets = ranges(#"\]\([ \t]*(?:<([^<>\r\n]*)>|((?:[^\s()<>]|\([^\s()]*\))+))"#, in: text)
        let wikiLinks = ranges(#"(\[\[(?:(?!\]\]|\[\[)[\s\S]){0,1000}\]\])"#, in: text)
        let shownWords = ranges(#"(\[(?:[^\[\]]|\[[^\[\]]{0,500}\]){0,1000}\])(?=\()"#, in: text)

        var edits: [(range: Range<String.Index>, new: String)] = []
        for target in wikiTargets {
            if let path = renamed(text[target], from: old, to: new) { edits.append((target, path)) }
        }
        for target in pathTargets {
            if let path = renamed(text[target], from: old, to: encoded(new)) { edits.append((target, path)) }
        }

        let web = #"://[^\s()<>\[\]"]{0,200}"#
        for link in ranges(#"carrel://(?<![\p{L}\p{N}]carrel://)(?<!\#(web)carrel://)(\#(encodedKey))(?=/)"#, in: text)
        where !shownWords.contains(where: { $0.contains(link.lowerBound) }) {
            edits.append((link, encoded(new)))
        }
        // Not part of an address (`me@old`, `https://site/@old`), nor the start of a longer key.
        let mail = #"[\p{L}\p{N}][._%+\-]{0,8}"#
        let citations = ranges(
            #"@(?<!\#(mail)@)(?<!\#(web)@)(?:(\#(key))(?![:.&+/\-]?[\p{L}\p{N}\p{M}_])|\{(\#(key))\})"#, in: text)
        let elsewhere = wikiLinks + pathTargets + shownWords
        for citation in citations where !elsewhere.contains(where: { $0.contains(citation.lowerBound) }) {
            edits.append((citation, new))
        }
        edits += bareCitekeys(key, in: text).map { ($0, new) }

        var result = ""
        var position = text.startIndex
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            result += text[position..<edit.range.lowerBound] + edit.new
            position = edit.range.upperBound
        }
        return (result + text[position...], edits.count)
    }

    /// The path with each whole component that is the key, or its note, changed; nil when none is.
    private static func renamed(_ target: Substring, from old: String, to new: String) -> String? {
        let isWeb = target.range(of: #"^(?:[A-Za-z][A-Za-z0-9+.\-]*:|/|www\.)"#, options: .regularExpression) != nil
        guard !isWeb else { return nil }
        let end = target.firstIndex { $0 == "#" || $0 == "?" } ?? target.endIndex
        var isChanged = false
        let parts = target[..<end].split(separator: "/", omittingEmptySubsequences: false).map { part in
            let mark = part.hasPrefix("@") ? "@" : ""
            let suffix = part.hasSuffix(".md") ? ".md" : ""
            let name = part.dropFirst(mark.count).dropLast(suffix.count)
            // To == both accent forms are the same, but not once they are encoded.
            guard name == old || forms(of: old).contains(where: { name == encoded($0) }) else { return String(part) }
            isChanged = true
            return mark + new + suffix
        }
        return isChanged ? parts.joined(separator: "/") + target[end...] : nil
    }

    /// The user may have written the note's own citekey without its `@`.
    private static func bareCitekeys(_ key: String, in text: String) -> [Range<String.Index>] {
        let lines = NoteLine.split(text)
        let yaml = lines[..<FrontMatter.bodyStart(lines)]
        guard let first = yaml.first, let last = yaml.last else { return [] }
        let top = text[first.content.startIndex..<last.content.endIndex]
        return ranges(#"(?m)^citekey:[ \t]*["']?(\#(key))["']?[ \t]*(?:#.*)?$"#, in: text)
            .filter { $0.upperBound <= top.endIndex }
    }

    /// Where the group that took part in each match is.
    private static func ranges(_ pattern: String, in text: String) -> [Range<String.Index>] {
        // Keys are escaped, so the pattern is always sound.
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            (1..<match.numberOfRanges).lazy.map { match.range(at: $0) }.first { $0.location != NSNotFound }
                .flatMap { Range($0, in: text) }
        }
    }
}
