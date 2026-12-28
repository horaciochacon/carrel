import Foundation
import Observation

/// Does something again whenever anything observable that it reads has changed, for code that is
/// not SwiftUI. It stops when it is let go.
@MainActor public final class Watch {
    private let apply: @MainActor () -> Void
    private var isDue = false

    /// Those with something to do, in the order it came up.
    private static var due: [Watch] = []
    private static var isPlanned = false

    /// - Parameter apply: runs at once, and then once for all changes made in one go.
    public init(_ apply: @escaping @MainActor () -> Void) {
        self.apply = apply
        run()
    }

    private func run() {
        isDue = false
        withObservationTracking(apply) { [weak self] in
            // Everything observed here belongs to the main actor.
            MainActor.assumeIsolated { self?.plan() }
        }
    }

    private func plan() {
        guard !isDue else { return }
        isDue = true
        Self.due.append(self)
        guard !Self.isPlanned else { return }
        Self.isPlanned = true
        // The change itself comes only after this notice of it.
        DispatchQueue.main.async { Self.catchUp() }
    }

    /// Does now what would be done in a moment. After a key press everything has to be in place
    /// before the next one, however fast the user types.
    public static func catchUp() {
        isPlanned = false
        // One may set off another; more rounds than this would be two chasing each other.
        for _ in 0..<20 where !due.isEmpty {
            let now = due
            due = []
            now.forEach { $0.run() }
        }
    }
}
