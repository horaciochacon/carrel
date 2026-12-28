import Foundation
import Library

/// Everywhere else, as OpenAlex knows it.
extension OpenPapers {
    private struct Work: Decodable {
        struct Place: Decodable {
            var is_oa: Bool?
            var doi: String?
            var landing_page_url: String?
            var pdf_url: String?
            var version: String?
        }
        var locations: [Place]?
        var best_oa_location: Place?
    }

    func elsewhere(_ doi: String) async throws(RegistryError) -> Found {
        guard let path = doi.addingPercentEncoding(withAllowedCharacters: Registry.unescaped),
            let data = try await get(URL(string: "https://api.openalex.org/works/doi:\(path)?select=locations,best_oa_location")),
            let work = try? JSONDecoder().decode(Work.self, from: data)
        else { return Found() }
        var found = Found()
        let open = (work.locations ?? []).filter { $0.is_oa == true }
        let files = open.compactMap { place -> File? in
            guard let url = place.pdf_url.flatMap(Self.safe), !Self.closed.contains(url.host() ?? "") else { return nil }
            // Some journals' own files are listed as a preprint, and only the page's address tells.
            let isOwn = [place.doi, place.landing_page_url].contains { $0.flatMap(Registry.doi) == doi }
            let kind: File.Kind =
                switch place.version {
                case _ where isOwn: .paper
                case "submittedVersion": .preprint
                case "acceptedVersion": .manuscript
                case "publishedVersion": .paper
                // Nobody says which version it is, so it is not called the paper.
                default: .copy
                }
            var file = File(url: url, kind: kind, isSure: false)
            file.isOwn = isOwn
            return file
        }
        found.papers = [File.Kind.paper, .manuscript, .copy, .preprint].flatMap { kind in
            let like = files.filter { $0.kind == kind }
            return like.filter(\.isOwn) + like.filter { !$0.isOwn }
        }
        found.page = (work.best_oa_location?.landing_page_url ?? open.first?.landing_page_url).flatMap(Self.safe)
        return found
    }

    /// These give PDFs to people only. The archive above has the same files.
    private static let closed: Set = ["pmc.ncbi.nlm.nih.gov", "www.ncbi.nlm.nih.gov", "europepmc.org"]

    /// Only addresses on the web, and never without encryption.
    private static func safe(_ address: String) -> URL? {
        guard var parts = URLComponents(string: address), ["http", "https"].contains(parts.scheme?.lowercased()),
            parts.host?.isEmpty == false
        else { return nil }
        parts.scheme = "https"
        return parts.url
    }
}
