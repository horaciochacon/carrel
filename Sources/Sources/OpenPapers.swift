import Foundation
import Library

/// Finds the PDF of a paper and its appendices where anyone may read them, by its DOI alone.
///
/// PubMed Central's open archive comes first, since it gives files to programs and keeps the appendices.
/// OpenAlex knows the other places, such as the publisher, arXiv and universities. Many of those turn
/// programs away, which is never worked around: the user can then open the page.
public struct OpenPapers: Sendable {
    public struct File: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// `copy` is one of which nobody says what version it is.
            case paper, preprint, manuscript, copy, appendix

            /// What it is called beside the paper's other PDFs.
            public var label: String {
                switch self {
                case .paper: "Main text"
                case .preprint: "Preprint"
                case .manuscript: "Accepted manuscript"
                case .copy: "Open copy"
                case .appendix: "Appendix"
                }
            }
        }

        public let url: URL
        public let kind: Kind
        /// In bytes; nil when nobody says.
        public let size: Int?
        /// Whether the place files it under this DOI. Others may hold another file by mistake.
        let isSure: Bool
        /// Whether it is listed under the paper's own DOI, though it may be its supplement.
        var isOwn = false
        /// What the paper calls it, such as "Supplementary Table 1"; nil when that is long or says nothing.
        public var name: String?
        /// Whether it is a Word file, of which a PDF has to be made.
        public var isWord: Bool { WordConverter.isWord(url.lastPathComponent) }

        public init(url: URL, kind: Kind, size: Int? = nil, isSure: Bool = true) {
            self.url = url
            self.kind = kind
            self.size = size
            self.isSure = isSure
        }
    }

    public struct Found: Equatable, Sendable {
        /// The best first. One is enough.
        public var papers: [File] = []
        /// PDFs and Word files.
        public var appendices: [File] = []
        /// Names of appendices that are neither, such as tables.
        public var others: [String] = []
        /// Where the user can read it.
        public var page: URL?
        /// Whether the open archive has the paper. If not, nobody can say whether there is an appendix.
        public var isArchived = false
        /// How many files about the review, and not the paper, were left out.
        public var reviews = 0
        /// Whether the open archive gave no answer, so that there may be a PDF and appendices all the same.
        public var isArchiveSilent = false
        /// Whether nobody could say where else the paper is.
        public var isIndexSilent = false

        public init() {}
    }

    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    public typealias Download = @Sendable (URLRequest) async throws -> (URL, HTTPURLResponse)
    private let fetch: Fetch
    private let download: Download

    public init(fetch: @escaping Fetch = Registry.live, download: @escaping Download = OpenPapers.live) {
        self.fetch = fetch
        self.download = download
    }

    /// An hour, as an appendix may have over a hundred megabytes.
    private static let session = Web.session(limit: 3600)

    public static let live: Download = { request in
        let (file, response) = try await session.download(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (file, response)
    }

    // MARK: Finding

    /// - Throws: `RegistryError`, only when nobody could be asked.
    public func find(doi text: String) async throws(RegistryError) -> Found {
        guard let doi = Registry.doi(from: text) else { throw .notFound }
        async let archive = result { () throws(RegistryError) in try await archived(doi) }
        async let places = result { () throws(RegistryError) in try await elsewhere(doi) }
        var found = Found()
        switch await (archive, places) {
        case (.failure(let error), .failure): throw error
        case (.failure(.cancelled), _), (_, .failure(.cancelled)): throw .cancelled
        case (.success(let archive), .success(let places)):
            found = archive
            found.papers += places.papers
            found.page = places.page ?? found.page
        case (.success(let archive), .failure):
            found = archive
            found.isIndexSilent = true
        case (.failure, .success(let places)):
            found = places
            found.isArchiveSilent = true
        }
        if let id = DOI.arXivID(doi), let url = URL(string: "https://arxiv.org/pdf/\(id)") {
            found.papers.removeAll { $0.url.host() == "arxiv.org" }
            found.papers.insert(File(url: url, kind: .paper), at: 0)
        }
        return found
    }

    private func result<Value: Sendable>(_ work: () async throws(RegistryError) -> Value) async -> Result<Value, RegistryError> {
        do throws(RegistryError) { return .success(try await work()) } catch { return .failure(error) }
    }

    // MARK: Getting

    /// - Returns: nil when there is nothing under that address.
    /// - Throws: also when the place is too busy to say.
    func get(_ url: URL?) async throws(RegistryError) -> Data? {
        guard let url else { return nil }
        let (body, response): (Data, HTTPURLResponse)
        do { (body, response) = try await fetch(Self.request(url)) } catch { throw Web.reason(error) }
        switch response.statusCode {
        case 200: return body
        case 400, 404: return nil
        // The archive says so of what it does not have, and anyone else of whom they turn away.
        case 403 where url.absoluteString.hasPrefix(Self.archive): return nil
        default: throw .unreadable
        }
    }

    private static func request(_ url: URL) -> URLRequest { Web.request(url, timeout: 30) }

    /// Brings a file to the Mac. The caller deletes it.
    /// - Parameter title: the paper's, to tell its PDF from another that was filed under it by mistake.
    /// - Returns: nil when the place gives no such file, or that of something else.
    /// - Throws: `RegistryError.cancelled`, or `.offline` when the connection failed.
    @concurrent public func bring(_ file: File, title: String) async throws(RegistryError) -> URL? {
        let (here, response): (URL, HTTPURLResponse)
        do { (here, response) = try await download(Self.request(file.url)) } catch { throw Web.reason(error) }
        let reading = response.statusCode == 200 && !file.isWord ? Self.reading(here) : nil
        guard response.statusCode == 200, file.isWord ? WordConverter.isWhole(here) : reading != nil,
            file.isSure || reading.map({ Self.isPaper($0, title: title, isOwn: file.isOwn) }) == true
        else {
            try? FileManager.default.removeItem(at: here)
            return nil
        }
        // The Mac gives a download to nobody but this user, unlike every other file in the library.
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: here.path)
        return here
    }

    /// - Returns: nil unless it is a whole PDF. One with a password is no use either.
    static func reading(_ file: URL) -> PDFReading? {
        (try? PDFSource.isPDF(file)) == true ? try? PDFReading(file) : nil
    }

    private static func isPaper(_ reading: PDFReading, title: String, isOwn: Bool) -> Bool {
        // Without a title, or with hardly a word on its pages, nobody could tell.
        guard title.contains(where: \.isLetter), reading.pages.map({ $0.text.count(where: \.isLetter) }).reduce(0, +) >= 40
        else { return false }
        let kind = OwnDOI.find(in: reading).kind
        // A reply is about another paper, and is still the paper with its own DOI.
        return kind != .supplement && (isOwn || kind != .aboutAnother) && TitleCheck.isPlausible(title, in: reading.pages.map(\.text))
    }
}
