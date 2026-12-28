import AppKit
import PDFKit

/// Times what happens in a window from what the user does until the result is drawn.
///
/// A window that is not on the screen is never drawn by the Mac, so there this does all the
/// drawing itself: the same layout and the same letters, on the same thread. What it cannot time is
/// the Mac putting the finished picture on the glass.
@MainActor final class Stopwatch {
    struct Late: LocalizedError {
        let name: String
        var errorDescription: String? { "“\(name)” was not done after \(Int(Stopwatch.patience)) seconds." }
    }
    struct Covered: LocalizedError {
        let errorDescription: String? =
            "The screen shows nothing of the window. Leave it in front, with nothing over it, and the Mac awake."
    }
    nonisolated private static let patience = 20.0

    var window: NSWindow?
    private let isVisible: Bool
    private var observer: CFRunLoopObserver?
    private var timer: Timer?
    private var tick: () -> Void = {}

    /// - Parameter isVisible: whether the window is on the screen. Then a time ends with the next
    ///   frame that the screen shows.
    init(isVisible: Bool) { self.isVisible = isVisible }

    /// - Returns: milliseconds from just before `action` until `isDone` says so and all is drawn.
    func time(_ name: String, _ action: () -> Void, until isDone: @escaping () -> Bool = { true }) async throws -> Double {
        let start = CACurrentMediaTime()
        action()
        return (try await end(name, isDone) - start) * 1000
    }

    /// The moment when `isDone` says so and all is drawn.
    func end(_ name: String, _ isDone: @escaping () -> Bool) async throws -> Double {
        draw()
        if !isDone() {
            let deadline = CACurrentMediaTime() + Self.patience
            let isInTime = await withCheckedContinuation { continuation in
                look {
                    self.draw()
                    let isDone = isDone()
                    guard isDone || CACurrentMediaTime() > deadline else { return }
                    self.stopLooking()
                    continuation.resume(returning: isDone)
                }
            }
            guard isInTime else { throw Late(name: name) }
        }
        return isVisible ? try await nextFrame() : CACurrentMediaTime()
    }

    // MARK: Looking

    /// At every turn of the run loop, after the Mac's own work, and at least once a millisecond, as
    /// PDFKit's threads do not wake it.
    private func look(_ check: @escaping () -> Void) {
        tick = check
        let timer = Timer(timeInterval: 0.001, repeats: true) { _ in }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let moments: CFRunLoopActivity = [.beforeWaiting, .afterWaiting]
        observer = CFRunLoopObserverCreateWithHandler(nil, moments.rawValue, true, .max) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private func stopLooking() {
        tick = {}
        timer?.invalidate()
        if let observer { CFRunLoopObserverInvalidate(observer) }
        (timer, observer) = (nil, nil)
    }

    // MARK: Drawing

    func draw() {
        guard let view = window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard !isVisible, let layer = view.layer else { return }
        func display(_ layer: CALayer) {
            guard !layer.isHidden else { return }
            layer.layoutIfNeeded()
            layer.displayIfNeeded()
            layer.sublayers?.forEach(display)
        }
        display(layer)
        CATransaction.flush()
    }

    private var link: CADisplayLink?
    private var shown: CheckedContinuation<Double, any Error>?
    /// How long to wait for a frame. A window that is covered gets none.
    static let patienceForFrame = Duration.seconds(3)

    /// When the screen shows what is drawn now.
    func nextFrame() async throws -> Double {
        CATransaction.flush()
        let late = Task { [weak self] in
            try await Task.sleep(for: Self.patienceForFrame)
            self?.finish(.failure(Covered()))
        }
        defer { late.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            shown = continuation
            link = window?.contentView?.displayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func frame(_ link: CADisplayLink) { finish(.success(link.targetTimestamp)) }

    private func finish(_ result: Result<Double, any Error>) {
        link?.invalidate()
        link = nil
        shown?.resume(with: result)
        shown = nil
    }
}

/// What the app takes from the Mac.
enum Usage {
    /// When this process began, in the time of `Date`.
    static var start: Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return nil }
        let time = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
    }

    /// Seconds of processor time so far, on all threads.
    static var processor: Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1_000_000 }
    }

    /// Megabytes, as Activity Monitor counts them.
    static var memory: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
