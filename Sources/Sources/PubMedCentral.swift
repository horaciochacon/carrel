import Foundation
import Library

/// The open archive of PubMed Central.
extension OpenPapers {
    static let archive = "https://pmc-oa-opendata.s3.amazonaws.com/"

    func archived(_ doi: String) async throws(RegistryError) -> Found {
        var question = URLComponents(string: "https://pmc.ncbi.nlm.nih.gov/tools/idconv/api/v1/articles/")
        question?.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "ids", value: doi)]
        guard let data = try await get(question?.url),
            let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let id = (answer["records"] as? [[String: Any]])?.first?["pmcid"] as? String,
            id.wholeMatch(of: /PMC\d+/) != nil
        else { return Found() }
        var found = Found()
        found.page = URL(string: "https://pmc.ncbi.nlm.nih.gov/articles/\(id)/")
        // With the dot, or PMC12 would bring PMC123 along.
        guard let list = try await get(URL(string: Self.archive + "?list-type=2&prefix=\(id).")) else { return found }
        let listing = Listing(list)
        guard let folder = listing.newest else { return found }
        // Without these the files are still worth having.
        async let article = try? get(URL(string: Self.archive + "\(folder)/\(folder).xml"))
        async let record = try? get(URL(string: Self.archive + "\(folder)/\(folder).json"))
        let told = Self.supplements(in: await article ?? Data())
        let about = await record.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let kind: File.Kind = about?["is_manuscript"] as? Bool == true ? .manuscript : .paper
        found.isArchived = true
        let own = Set(["pdf", "xml", "txt", "json"].map { "\(folder).\($0)" })
        for entry in listing.entries(in: folder) where entry.name == "\(folder).pdf" {
            if let url = Self.address(folder, entry.name) { found.papers.append(File(url: url, kind: kind, size: entry.size)) }
        }
        // In the order in which the paper names them.
        let rest = listing.entries(in: folder).filter { !own.contains($0.name) }
            .sorted { one, other in
                let places = [one, other].map { entry in told.firstIndex { $0.file == entry.name } ?? told.count }
                return places[0] == places[1] ? one.name.localizedStandardCompare(other.name) == .orderedAscending : places[0] < places[1]
            }
        for entry in rest {
            let words = told.first { $0.file == entry.name }?.words ?? ""
            guard !Self.isAboutReview(words) else {
                found.reviews += 1
                continue
            }
            switch (entry.name as NSString).pathExtension.lowercased() {
            case let type where type == "pdf" || WordConverter.types.contains(type):
                guard let url = Self.address(folder, entry.name) else { continue }
                var file = File(url: url, kind: .appendix, size: entry.size)
                file.name = Self.name(from: words)
                found.appendices.append(file)
            case "jpg", "jpeg", "gif", "png", "tif", "tiff", "html", "htm": break
            default: found.others.append(entry.name)
            }
        }
        return found
    }

    private static func address(_ folder: String, _ name: String) -> URL? {
        URL(string: archive)?.appending(path: folder).appending(path: name)
    }

    /// "S1 Table" of "S1 Table. All the countries and their sources."
    static func name(from words: String) -> String? {
        let start = words.split(whereSeparator: { ".:;(".contains($0) }).first ?? ""
        let name = start.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Only what says by itself that it is no main text.
        return name.count <= 32 && !name.lowercased().contains("main text")
            && name.contains(/(?i)^(supplement|appendi|additional file)|^S\d/) ? name : nil
    }

    /// What journals put beside the appendix, and nobody means by it.
    static func isAboutReview(_ words: String) -> Bool {
        // "List of peer-reviewed articles" is an appendix.
        words.lowercased().contains(
            /(^\W*|transparent )peer.?review\W*$|peer.?review(er)? (file|report|comments|history|information)|reporting (summary|checklist)|reviewer comments|decision letter|author response|editorial assessment/
        )
    }

    /// The files that an article calls supplementary, with what it says of each.
    static func supplements(in article: Data) -> [(file: String, words: String)] {
        guard let document = try? XMLDocument(data: article, options: [.nodeLoadExternalEntitiesNever]),
            let nodes = try? document.nodes(
                forXPath: "//*[local-name()='supplementary-material' or local-name()='inline-supplementary-material']")
        else { return [] }
        return nodes.flatMap { node -> [(file: String, words: String)] in
            // Not by a path, which for the last one in a document also finds what comes after it.
            let own = [node] + inside(node, ["media"])
            let words = inside(node, ["label", "caption"]).compactMap(\.stringValue).joined(separator: " ")
            return own.compactMap { file in
                (file as? XMLElement)?.attributes?.first { $0.localName == "href" }?.stringValue.map { ($0, words) }
            }
        }
    }

    private static func inside(_ node: XMLNode, _ names: Set<String>) -> [XMLNode] {
        (node.children ?? []).flatMap { child in (names.contains(child.localName ?? "") ? [child] : []) + inside(child, names) }
    }

    /// The archive's list of an article's files, each version in a folder of its own.
    struct Listing {
        private var files: [(folder: String, name: String, size: Int?)] = []

        init(_ data: Data) {
            guard let document = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
                let nodes = try? document.nodes(forXPath: "//*[local-name()='Contents']")
            else { return }
            files = nodes.compactMap { node in
                func text(_ name: String) -> String? { node.children?.first { $0.localName == name }?.stringValue }
                guard let parts = text("Key")?.split(separator: "/", omittingEmptySubsequences: false), parts.count == 2, !parts[1].isEmpty
                else { return nil }
                return (String(parts[0]), String(parts[1]), text("Size").flatMap(Int.init))
            }
        }

        var newest: String? {
            Set(files.map(\.folder)).filter { Self.version($0) != nil }.max { (Self.version($0) ?? 0) < (Self.version($1) ?? 0) }
        }
        private static func version(_ folder: String) -> Int? { folder.split(separator: ".").last.flatMap { Int($0) } }

        func entries(in folder: String) -> [(name: String, size: Int?)] { files.filter { $0.folder == folder }.map { ($0.name, $0.size) } }
    }
}
