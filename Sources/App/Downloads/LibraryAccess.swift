import Foundation
import Kit
import Library

/// The way to a paper through the user's university library: it opens in their own browser, where they
/// sign in and download it themselves, and the PDF is taken from Downloads. The app never signs in, and
/// asks the library for nothing itself.
@MainActor enum LibraryAccess {
    static let proxy = Setting(
        "access.library-proxy", "",
        about: "What your library puts before an address to open it off campus. Without it, papers are not opened through a library.",
        allowed: "an address in quotes, such as \"https://proxy.example.edu/login?url=\"", written: "\"\""
    ) { value in
        guard case .text(let text) = value else { return nil }
        guard !text.isEmpty else { return "" }
        guard text.hasPrefix("https://"), let host = URL(string: text)?.host(), host.contains(".") else { return nil }
        return text
    }

    static let command = Command(
        id: "open-through-library", title: "Open Through My Library", menu: "Paper", standing: .first,
        isAvailable: { doi(in: $0) != nil }
    ) { workspace, _ in
        if let key = PaperCommands.target(in: workspace) { open(key, in: workspace) }
    }

    private static func doi(in workspace: Workspace) -> String? {
        PaperCommands.target(in: workspace).flatMap(workspace.catalogue.paper)?.reference.doi
    }

    static func open(_ key: String, in workspace: Workspace) {
        guard let doi = workspace.catalogue.paper(key)?.reference.doi else { return }
        let proxy = workspace.configuration[proxy]
        guard !proxy.isEmpty else {
            workspace.notice =
                "Choose Settings… and set library-proxy to what your library puts before an address, such as “https://proxy.example.edu/login?url=”."
            return
        }
        guard let address = address(of: doi, through: proxy) else { return }
        let shell = Shell.of(workspace)
        shell.downloads.wait(for: doi, in: workspace) { shell.browse(address) }
    }

    static func address(of doi: String, through proxy: String) -> URL? {
        var allowed = CharacterSet.urlPathAllowed
        // They would end the address, or be taken for something else in it.
        allowed.remove(charactersIn: ";&=+%")
        guard let doi = LibraryStore.bareDOI(doi).addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        let paper = "https://doi.org/\(doi)"
        // This form of the proxy's address wants the other one in code.
        guard proxy.hasSuffix("qurl=") else { return URL(string: proxy + paper) }
        return paper.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: proxy + $0) }
    }
}
