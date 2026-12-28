import CoreServices
import Foundation

/// Tells which folders right below one folder have changed, at any depth.
final class FolderWatcher {
    enum Event: Sendable {
        case names(Set<String>)
        /// Changes were missed, or the folder itself was moved.
        case everything
    }

    /// Kept alive by the stream, which may still be in a callback when the watcher goes.
    private final class Receiver: Sendable {
        let prefix: String
        let onEvent: @Sendable (Event) -> Void

        init(prefix: String, onEvent: @escaping @Sendable (Event) -> Void) {
            self.prefix = prefix
            self.onEvent = onEvent
        }

        func receive(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
            let missed = FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                    | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
            guard !flags.contains(where: { $0 & missed != 0 }), paths.allSatisfy({ $0.hasPrefix(prefix) }) else {
                onEvent(.everything)
                return
            }
            onEvent(.names(Set(paths.compactMap { $0.dropFirst(prefix.count).split(separator: "/").first.map(String.init) })))
        }
    }

    private let stream: FSEventStreamRef

    /// - Parameter latency: how long changes are gathered before they are told, in seconds.
    init?(folder: URL, latency: Double = 0.2, onEvent: @escaping @Sendable (Event) -> Void) {
        // Events name the real path, whatever links lead to the folder.
        guard let real = realpath(folder.path, nil) else { return nil }
        defer { free(real) }
        let path = String(cString: real)
        let receiver = Receiver(prefix: path.hasSuffix("/") ? path : path + "/", onEvent: onEvent)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passRetained(receiver).toOpaque(), retain: nil,
            release: { info in
                if let info { Unmanaged<Receiver>.fromOpaque(info).release() }
            }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            Unmanaged<Receiver>.fromOpaque(info).takeUnretainedValue()
                .receive(paths, Array(UnsafeBufferPointer(start: flags, count: count)))
        }
        let options = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
        guard
            let stream = FSEventStreamCreate(
                nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                FSEventStreamCreateFlags(options))
        else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "local.carrel.watcher", qos: .userInitiated))
        FSEventStreamStart(stream)
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
