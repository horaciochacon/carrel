import Kit

/// Where the user was before each jump.
struct History {
    private var back: [PagePosition] = []
    private var forward: [PagePosition] = []
    private static let most = 100

    mutating func jumped(from place: PagePosition) {
        forward = []
        if back.last != place { back.append(place) }
        back.removeFirst(max(0, back.count - Self.most))
    }

    /// - Parameter offset: negative for back.
    /// - Returns: where to go; nil at either end.
    mutating func go(_ offset: Int, from now: PagePosition) -> PagePosition? {
        var place: PagePosition?
        for _ in 0..<min(abs(offset), Self.most) {
            if offset < 0 {
                guard let last = back.popLast() else { break }
                forward.append(place ?? now)
                place = last
            } else {
                guard let last = forward.popLast() else { break }
                back.append(place ?? now)
                place = last
            }
        }
        return place
    }
}

extension PagePosition {
    /// Going back to a place ends a tiny fraction of a point beside it.
    func isSame(as other: PagePosition?) -> Bool {
        guard let other, page == other.page else { return false }
        guard let y, let otherY = other.y else { return y == nil && other.y == nil }
        return abs(y - otherY) < 0.5
    }
}
