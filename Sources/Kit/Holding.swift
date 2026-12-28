extension Workspace {
    /// Does something that the workspace has to be there for until it is done, also when its window closes.
    @discardableResult public func holding(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Task {
            await work()
            withExtendedLifetime(self) {}
        }
    }
}
