import Foundation
import Testing

@testable import Sources

func response(to request: URLRequest, status: Int = 200) throws -> HTTPURLResponse {
    let url = try #require(request.url)
    return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
}

func answer(_ request: URLRequest, _ body: String, status: Int = 200) throws -> (Data, HTTPURLResponse) {
    (Data(body.utf8), try response(to: request, status: status))
}

/// Answers the agency question for a Crossref DOI and hands the record question to `record`.
func registry(status: Int = 200, record: String) -> Registry {
    Registry { request in
        let isAgency = request.url?.path.hasPrefix("/doiRA/") == true
        return try answer(request, isAgency ? #"[{"RA":"Crossref"}]"# : record, status: isAgency ? 200 : status)
    }
}

/// A file in a folder of its own, which the caller removes.
func temporaryFile(_ data: Data, name: String = "paper.pdf") throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: name)
    try data.write(to: file)
    return file
}
