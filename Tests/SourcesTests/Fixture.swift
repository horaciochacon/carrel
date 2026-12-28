import Foundation
import Library
import Testing

/// A saved registry record, with the entry it should become.
struct Fixture: Sendable, CustomTestStringConvertible {
    let name: String
    let csl: Data
    let expected: Reference

    var testDescription: String { name }

    static let all: [Fixture] = {
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Fixtures") ?? []
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap(Fixture.init)
    }()

    private init?(url: URL) {
        guard let data = try? Data(contentsOf: url),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let record = object["csl"],
            let csl = try? JSONSerialization.data(withJSONObject: record),
            let expected = object["expected"] as? [String: Any],
            let type = expected["type"] as? String,
            let key = expected["key"] as? String,
            let fields = expected["fields"] as? [String: String]
        else { return nil }
        name = url.deletingPathExtension().lastPathComponent
        self.csl = csl
        self.expected = Reference(type: type, key: key, fields: fields)
    }
}
