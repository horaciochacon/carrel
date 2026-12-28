import Foundation

extension HTTPURLResponse {
    /// What a server that is not there says to a request.
    public static func to(_ url: URL, status: Int = 200) throws -> HTTPURLResponse {
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badServerResponse)
        }
        return response
    }
}
