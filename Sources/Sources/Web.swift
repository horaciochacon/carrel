import Foundation

/// What every question to a service on the web has in common.
enum Web {
    /// Ephemeral, so nothing about one lookup is kept or sent with the next.
    /// - Parameter limit: how many seconds a whole answer may take; the system's own limit when nil.
    static func session(limit: TimeInterval? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        if let limit { configuration.timeoutIntervalForResource = limit }
        return URLSession(configuration: configuration)
    }

    static func request(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("carrel/1.0", forHTTPHeaderField: "User-Agent")
        // The system would otherwise send the user's own language list.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        return request
    }

    /// Why there was no answer at all.
    static func reason(_ error: any Error) -> RegistryError {
        // The session says so in its own way when the task it runs in is cancelled.
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled ? .cancelled : .offline
    }
}
