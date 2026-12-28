extension String {
    /// With a capital at the start, and the rest as it is.
    public var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
