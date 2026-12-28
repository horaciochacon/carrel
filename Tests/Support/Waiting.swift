import Foundation
import Testing

/// Waits until something holds. A long limit costs time only where a test fails anyway.
/// - Parameter pause: between two looks. With none, not even a short moment is missed.
/// - Returns: whether it came to hold in time.
public func eventually(
    within time: Duration = .seconds(20), every pause: Duration = .milliseconds(10), isolation: isolated (any Actor)? = #isolation,
    _ holds: () async throws -> Bool
) async rethrows -> Bool {
    let end = ContinuousClock.now + time
    while ContinuousClock.now < end {
        if try await holds() { return true }
        if pause == .zero { await Task.yield() } else { try? await Task.sleep(for: pause) }
    }
    return try await holds()
}

/// Whether this is one of the shared Macs that test what is pushed. They are slow, and now and then they stand still.
public let isOnSharedMac = ProcessInfo.processInfo.environment["CI"] != nil

extension Trait where Self == ConditionTrait {
    /// For a test whose point is a time limit, which says nothing on a shared Mac.
    public static var timed: Self { .disabled(if: isOnSharedMac, "It measures time, and shared Macs are too slow for it.") }
}
