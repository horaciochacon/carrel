import SwiftUI

extension View {
    /// The look of what stands over the window, such as the palette or a form.
    public func floatingCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        return background(Color.theme(Theme.card))
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.theme(Theme.line)) }
            .shadow(color: .black.opacity(0.22), radius: 28, y: 12)
    }
}
