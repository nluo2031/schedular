import AppKit
import CoreGraphics
import PetCore

/// Watches how long the Mac has had no keyboard/mouse input, and when I come back after being
/// away, hands the away-interval to the Store, which turns it into an automatic wake-up or break
/// (see ActivityInference). No permissions needed: idle time is public system info.
@MainActor
final class IdleMonitor {
    private let store: Store
    private var timer: Timer?
    /// When the current away-interval began (nil = I'm at the Mac).
    private var awaySince: Date?
    private var lastPoll = Date()

    /// Idle this long before we consider me "away".
    private let awayThreshold: TimeInterval = 60
    private let pollInterval: TimeInterval = 30

    init(store: Store) { self.store = store }

    func start() {
        let t = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        // A sleeping Mac runs no timers, so also check right when it wakes up.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        let now = Date()
        // Seconds since the last input event of any kind (~0 = "any input event type").
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                           eventType: CGEventType(rawValue: ~0)!)

        // A big jump between polls means the Mac was asleep (lid closed): I was away since
        // the last poll, even if the idle counter got reset by the wake-up keypress.
        if now.timeIntervalSince(lastPoll) > pollInterval * 4, awaySince == nil {
            awaySince = lastPoll
        }
        lastPoll = now

        if idle >= awayThreshold {
            if awaySince == nil { awaySince = now.addingTimeInterval(-idle) }
        } else if let start = awaySince {
            // Back at the Mac. The away-interval ended at my first input.
            let end = now.addingTimeInterval(-idle)
            awaySince = nil
            if end > start { store.recordIdleGap(start: start, end: end) }
        }
    }
}
