import Foundation
import Library

/// Adds a paper from a DOI or an arXiv number, typed or pasted.
public struct DOISource: Source {
    public let id = "doi"
    private let registry: Registry

    public init(registry: Registry = Registry()) { self.registry = registry }

    /// - Throws: `RegistryError` when it is a DOI, but no reference came for it.
    public func draft(from input: SourceInput, used: Set<String>) async throws -> Draft? {
        guard case .text(let text) = input, let doi = Registry.doi(from: text) else { return nil }
        return Draft(reference: try await registry.reference(doi: doi, used: used), doi: doi)
    }
}
