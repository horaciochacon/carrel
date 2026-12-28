import CoreGraphics

extension PageText {
    /// The box of a character, or of the nearest one before it that has a place.
    func box(at offset: Int) -> CGRect? {
        guard !starts.isEmpty else { return nil }
        return boxes[...character(at: offset)].last { !$0.isNull }
    }

    /// A thin bar at one side of a character, however the text runs.
    func caret(at offset: Int, isAfter: Bool) -> CGRect? {
        guard let box = box(at: offset) else { return nil }
        let place = character(at: offset)
        let direction = layout.first { $0.characters.contains(place) }?.direction ?? .right
        let width: CGFloat = 1.6
        func bar(atMin: Bool, isUpright: Bool) -> CGRect {
            isUpright
                ? CGRect(x: (atMin ? box.minX : box.maxX) - width / 2, y: box.minY, width: width, height: box.height)
                : CGRect(x: box.minX, y: (atMin ? box.minY : box.maxY) - width / 2, width: box.width, height: width)
        }
        return switch direction {
        case .right: bar(atMin: !isAfter, isUpright: true)
        case .left: bar(atMin: isAfter, isUpright: true)
        case .up: bar(atMin: !isAfter, isUpright: false)
        case .down: bar(atMin: isAfter, isUpright: false)
        }
    }
}
