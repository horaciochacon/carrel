import Foundation

extension [String] {
    /// "one, two, and three", in English like the rest of the app, whatever the Mac speaks.
    var inWords: String { formatted(.list(type: .and).locale(.init(identifier: "en"))) }
}
