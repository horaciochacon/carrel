/// Makes the same change to a list that has itself changed.
enum Merge {
    /// - Returns: `stored` with what was added, changed or removed between `old` and `new`, in
    ///   the order of `new` if nobody else added or removed anything.
    static func apply<Item, ID: Hashable>(
        from old: [Item], to new: [Item], on stored: [Item], id: (Item) -> ID, isSame: (Item, Item) -> Bool
    ) -> [Item] {
        let before = Dictionary(old.map { (id($0), $0) }) { $1 }
        let after = Dictionary(new.map { (id($0), $0) }) { $1 }
        func isUntouched(_ item: Item) -> Bool { before[id(item)].map { isSame($0, item) } ?? false }

        let there = Set(stored.map(id))
        let kept = stored.compactMap { item in
            guard let now = after[id(item)] else { return before[id(item)] == nil ? item : nil }
            return isUntouched(now) ? item : now
        }
        let merged = kept + new.filter { !there.contains(id($0)) && !isUntouched($0) }
        guard stored.map(id) == old.map(id) else { return merged }
        let byID = Dictionary(merged.map { (id($0), $0) }) { $1 }
        return new.compactMap { byID[id($0)] }
    }
}
