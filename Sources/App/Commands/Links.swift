import Foundation
import Kit

/// `carrel://key/part/highlight`, as the links in notes have it. The last two may be missing.
struct PaperLink: Equatable {
    let key: String
    var part: String?
    var highlight: String?

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "carrel" else { return nil }
        // Taken from the text, because a web address would not keep every key as it is.
        let path = url.absoluteString.dropFirst("carrel:".count).drop { $0 == "/" }.prefix { $0 != "?" && $0 != "#" }
        let names = path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        guard let key = names.first else { return nil }
        self.key = key
        part = names.count > 1 ? names[1] : nil
        highlight = names.count > 2 ? names[2] : nil
    }

    /// Opens it once the library is there, and says so if it has no such paper.
    @MainActor func open(in workspace: Workspace) {
        workspace.open(key, part: part, highlight: highlight)
        guard workspace.catalogue.paper(key) == nil else { return }
        Task { [key, weak workspace] in
            guard let catalogue = workspace?.catalogue else { return }
            for await isRead in Observations({ catalogue.isRead }) where isRead { break }
            if await catalogue.arrival(of: key) == nil {
                workspace?.notice = "The link leads to \(key), which is not in the library."
            }
        }
    }
}
