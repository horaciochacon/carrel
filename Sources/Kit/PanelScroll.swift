import SwiftUI

extension EnvironmentValues {
    /// Scrolls the right panel, for a section that has to bring one of its rows into sight. The
    /// panel scrolls as a whole, so no section has a scroll view of its own.
    @Entry public var panelScroll: ScrollViewProxy?
}
