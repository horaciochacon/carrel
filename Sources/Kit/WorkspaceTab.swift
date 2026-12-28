/// A place in a PDF.
public struct PagePosition: Codable, Equatable, Sendable {
    /// Counted from 0. It may be past the end, if the PDF was replaced by a shorter one.
    public var page: Int
    /// What is at the top of the window, in PDF page coordinates; nil for the top of the page.
    public var y: Double?

    public init(page: Int, y: Double? = nil) {
        self.page = page
        self.y = y
    }

    /// The page is still worth having when the place on it cannot be read.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        page = try fields.decode(Int.self, forKey: .page)
        y = try? fields.decode(Double.self, forKey: .y)
    }
}

/// One bad item in a list does not spoil the others.
struct Readable<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) { value = try? Value(from: decoder) }
}

/// An open tab. A paper has at most one per kind of view.
public struct WorkspaceTab: Codable, Equatable, Sendable, Identifiable {
    /// The id of the view that shows papers.
    public static let reader = "reader"

    /// The `WorkspaceView` that shows it.
    public var view: String
    /// A paper's key; nil for a view that is not about one paper.
    public var paper: String?
    /// The id of the PDF on show; nil while the paper has none.
    public var part: String?
    /// Where each PDF was left, by its id.
    public var positions: [String: PagePosition]

    public var id: String { "\(view)/\(paper ?? "")" }

    public init(view: String = WorkspaceTab.reader, paper: String? = nil, part: String? = nil, positions: [String: PagePosition] = [:]) {
        self.view = view
        self.paper = paper
        self.part = part
        self.positions = positions
    }

    /// Only a wrong paper or part makes a saved tab useless; anything else has a stand-in.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        view = try fields.decodeIfPresent(String.self, forKey: .view) ?? Self.reader
        paper = try fields.decodeIfPresent(String.self, forKey: .paper)
        part = try fields.decodeIfPresent(String.self, forKey: .part)
        let readable = try? fields.decodeIfPresent([String: Readable<PagePosition>].self, forKey: .positions)
        positions = readable?.compactMapValues(\.value) ?? [:]
    }
}
