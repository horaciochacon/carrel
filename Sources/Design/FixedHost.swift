import SwiftUI

extension NSHostingView {
    /// As large as its frame says and no other, whatever its content asks for and wherever the window's
    /// own bars are. Asking the content for its size on every change would cost time.
    public convenience init(fixed content: Content) {
        self.init(rootView: content)
        sizingOptions = []
        safeAreaRegions = []
    }
}
