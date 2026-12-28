import Foundation

/// A way of bringing papers in. It lives here, and not with the other contracts in `Kit`, so
/// that sources need no interface code.
public protocol Source: Sendable {
    var id: String { get }

    /// - Parameter used: citation keys already taken.
    /// - Returns: nil when the input is not for this source, so that the next one can try.
    func draft(from input: SourceInput, used: Set<String>) async throws -> Draft?
}

public enum SourceInput: Sendable {
    case file(URL)
    case text(String)
}

/// A paper about to be added, as far as a source could find out.
public struct Draft: Sendable {
    /// nil when the user has to give the details.
    public var reference: Reference?
    public var pdf: URL?
    /// The DOI that was typed or found, also when no reference came for it.
    public var doi: String?
    /// Why there is no reference, in words for the user.
    public var problem: String?
    /// The DOI of the paper that the PDF is a supplement to, if the PDF gives it.
    public var supplementTo: String?

    public init(
        reference: Reference? = nil, pdf: URL? = nil, doi: String? = nil, problem: String? = nil,
        supplementTo: String? = nil
    ) {
        self.reference = reference
        self.pdf = pdf
        self.doi = doi
        self.problem = problem
        self.supplementTo = supplementTo
    }
}
