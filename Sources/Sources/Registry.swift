import Foundation
import Library

public enum RegistryError: Error, Equatable {
    /// Nobody has registered this DOI, or the text is not one.
    case notFound
    /// The registry could not be reached.
    case offline
    /// The registry answered with something that is not a usable record.
    case unreadable
    /// The caller no longer wants the answer.
    case cancelled
}

extension RegistryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notFound: "Nobody has registered this DOI. Check it, or add the details by hand."
        case .offline: "No internet connection. Try again, or add the details by hand."
        case .unreadable: "The DOI registry gave no usable answer. Try again later, or add the details by hand."
        case .cancelled: "The search was stopped."
        }
    }
}

/// Looks a DOI up at doi.org.
public struct Registry: Sendable {
    private let fetch: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let session = Web.session()

    public static let live: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = { request in
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    public init(fetch: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = Registry.live) {
        self.fetch = fetch
    }

    /// The lower-case DOI in a pasted DOI, doi.org link or arXiv number; nil for other text.
    public static func doi(from text: String) -> String? { DOI.typed(text) }

    /// - Parameter used: citation keys the new one must not repeat.
    public func reference(doi: String, used: Set<String>) async throws(RegistryError) -> Reference {
        guard let doi = Self.doi(from: doi), let path = doi.addingPercentEncoding(withAllowedCharacters: Self.unescaped)
        else { throw .notFound }

        let answer = try await json("https://doi.org/doiRA/\(path)", accept: "application/json")
        guard let agency = (answer as? [[String: Any]])?.first?["RA"] as? String, !agency.isEmpty else {
            // A readable answer with no agency is how doi.org says the DOI does not exist.
            throw .notFound
        }
        let record = try await get("https://doi.org/\(path)", accept: "application/vnd.citationstyles.csl+json")
        return try Normalise.reference(csl: record, used: used)
    }

    /// What stands in an address as it is. The rest of a DOI is percent-encoded.
    static let unescaped = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-~/")

    private func json(_ url: String, accept: String) async throws(RegistryError) -> Any {
        let body = try await get(url, accept: accept)
        guard let value = try? JSONSerialization.jsonObject(with: body) else { throw .unreadable }
        return value
    }

    private func get(_ address: String, accept: String) async throws(RegistryError) -> Data {
        guard let url = URL(string: address) else { throw .notFound }
        var request = Web.request(url, timeout: 20)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let body: Data
        let response: HTTPURLResponse
        do { (body, response) = try await fetch(request) } catch { throw Web.reason(error) }
        switch response.statusCode {
        case 200: return body
        case 404: throw .notFound
        default: throw .unreadable
        }
    }
}
