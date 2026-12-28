import Foundation
import Library
import Testing

@testable import Sources

private typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

private func failure(_ registry: Registry, doi: String = "10.1000/x") async -> RegistryError? {
    do throws(RegistryError) {
        _ = try await registry.reference(doi: doi, used: [])
        return nil
    } catch {
        return error
    }
}

@Test func recognisesIdentifiers() {
    #expect(Registry.doi(from: " https://doi.org/10.1073/PNAS.1910114117 ") == "10.1073/pnas.1910114117")
    #expect(Registry.doi(from: "arxiv:2001.00001") == "10.48550/arxiv.2001.00001" && Registry.doi(from: "climate niche") == nil)
}

@Test(arguments: [
    ("10.1000/Abc", "10.1000/abc"),
    ("DOI: 10.1000/abc", "10.1000/abc"),
    ("http://dx.doi.org/10.1000/abc", "10.1000/abc"),
    (" doi:10.1000/abc\n", "10.1000/abc"),
    ("DOI 10.1000/abc", "10.1000/abc"),
    ("doi:https://doi.org/10.1000/abc", "10.1000/abc"),
    ("doi.org/10.1000/abc", "10.1000/abc"),
    ("www.doi.org/10.1000/abc?from=mail#top", "10.1000/abc"),
    ("<https://doi.org/10.1000/abc>", "10.1000/abc"),
    ("“10.1000/abc.12”", "10.1000/abc.12"),
    ("10.1000/abc.12.", "10.1000/abc.12"),
    ("10.1000\u{2010}1", nil),
    ("10.1000/a\u{2010}b\u{200B}", "10.1000/a-b"),
    (
        "https://doi.org/10.1002/%28SICI%291097-0258%2819980815%2917%3A15%3C1661%3A%3AAID%3E3.0.CO%3B2-2",
        "10.1002/(sici)1097-0258(19980815)17:15<1661::aid>3.0.co;2-2"
    ),
    ("10.1016/S0140-6736(20)30183-5", "10.1016/s0140-6736(20)30183-5"),
    ("10.1016/s0140-6736(20)", "10.1016/s0140-6736(20)"),
    // arXiv registers a paper, not its versions.
    ("2001.00001v2", "10.48550/arxiv.2001.00001"),
    ("arXiv: 1712.0583", "10.48550/arxiv.1712.0583"),
    ("https://arxiv.org/abs/2001.00001v2", "10.48550/arxiv.2001.00001"),
    ("arxiv.org/pdf/2001.00001.pdf", "10.48550/arxiv.2001.00001"),
    ("hep-th/9901001", "10.48550/arxiv.hep-th/9901001"),
    ("arXiv:hep-th/9901001v3", "10.48550/arxiv.hep-th/9901001"),
    ("math.GT/0309136", "10.48550/arxiv.math/0309136"),
    ("https://doi.org/10.48550/arXiv.2001.00001", "10.48550/arxiv.2001.00001"),
    ("10.48550/arXiv.2001.00001v2", "10.48550/arxiv.2001.00001"),
    ("arXiv:2001.00001v2 [cs.LG]", "10.48550/arxiv.2001.00001"),
    ("arXiv:2001.00001v2 [cs.LG] 3 Jan 2020", "10.48550/arxiv.2001.00001"),
    ("https://arxiv.org/abs/2001.00001/", "10.48550/arxiv.2001.00001"),
    ("(10.1000/abc)", "10.1000/abc"),
    ("(arXiv:2001.00001)", "10.48550/arxiv.2001.00001"),
])
func readsIdentifiers(text: String, doi: String?) {
    #expect(Registry.doi(from: text) == doi)
}

@Test(arguments: [
    "", "10.5 million deaths", "10.1000", "arxiv:", "https://doi.org/", "xu2020", "10.5/month", "2099.99999",
    "2020.1234", "city/2001001", "see 10.1000/abc", "10.1000/abc and 10.1000/def", "https://example.org/10.1000/abc", "0140-6736",
])
func refusesOtherText(text: String) {
    #expect(Registry.doi(from: text) == nil)
}

@Test func failuresAreDistinct() async {
    #expect(await failure(registry(status: 404, record: "")) == .notFound)
    #expect(await failure(Registry { _ in throw URLError(.notConnectedToInternet) }) == .offline)
    #expect(await failure(registry(record: "<!DOCTYPE html><title>Sorry</title>")) == .unreadable)
    #expect(await failure(registry(status: 503, record: "{}")) == .unreadable)
    #expect(await failure(Registry { try answer($0, #"[{"status":"DOI does not exist"}]"#) }) == .notFound)
    #expect(await failure(Registry { try answer($0, "<html>") }) == .unreadable)
    #expect(await failure(registry(record: "{}"), doi: "climate niche") == .notFound)
}

@Test func aCancelledRequestIsNotOffline() async {
    #expect(await failure(Registry { _ in throw URLError(.cancelled) }) == .cancelled)
    #expect(await failure(Registry { _ in throw CancellationError() }) == .cancelled)
    // However the request reports it.
    let task = Task {
        await failure(
            Registry { _ in
                while !Task.isCancelled { await Task.yield() }
                throw URLError(.networkConnectionLost)
            })
    }
    task.cancel()
    #expect(await task.value == .cancelled)
}

@Test func nothingIsKeptBetweenRequests() {
    let configuration = Registry.session.configuration
    #expect(configuration.httpCookieStorage == nil && !configuration.httpShouldSetCookies && configuration.urlCache == nil)
}

@Test func failuresAreToldInWords() {
    #expect(RegistryError.offline.localizedDescription == "No internet connection. Try again, or add the details by hand.")
}

/// The two requests, and what they say about who is asking.
@Test func asksTheRegistryPolitely() async throws {
    let fetch: Fetch = { request in
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "carrel/1.0")
        #expect(request.timeoutInterval == 20)
        switch request.url?.absoluteString {
        case "https://doi.org/doiRA/10.1000/a%28b%29%3Cc%3E":
            return try answer(request, #"[{"DOI":"x","RA":"DataCite"}]"#)
        case "https://doi.org/10.1000/a%28b%29%3Cc%3E":
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.citationstyles.csl+json")
            return try answer(
                request,
                #"{"type":"dataset","DOI":"10.1000/A(B)<C>","title":"Grid","author":[{"family":"Lee","given":"A"}],"issued":{"date-parts":[[2020,3]]}}"#
            )
        default:
            Issue.record("unexpected request \(request.url?.absoluteString ?? "")")
            throw URLError(.badURL)
        }
    }
    let r = try await Registry(fetch: fetch).reference(doi: "10.1000/A(B)<C>", used: ["lee2020grid"])
    #expect(r.type == "dataset" && r.key == "lee2020gridx" && r.fields["date"] == "2020" && r.doi == "10.1000/a(b)<c>")
}
