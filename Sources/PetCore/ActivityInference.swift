import Foundation

/// Turns "I was away from my Mac from A to B" into a wake-up or a break, so I don't have to
/// tap buttons for them (design principle: one tap or it won't happen, and zero taps is better).
public enum ActivityInference {
    /// Away at least this long counts as a break.
    public static let minBreakMinutes: Double = 10
    /// Away at least this long, ending in the morning window, counts as sleep → a wake-up.
    public static let minSleepHours: Double = 4
    /// The hours (local) a sleep gap may end in to count as waking up.
    public static let wakeEndHours = 4..<14
    /// If more than this fraction of the gap was inside a calendar event, I was in class or a
    /// meeting, not resting, so it's not a break.
    public static let maxBusyFraction: Double = 0.5

    public static func classify(gapStart: Date, gapEnd: Date, events: [FixedEvent],
                                calendar: Calendar = .current) -> CheckInKind? {
        let minutes = gapEnd.timeIntervalSince(gapStart) / 60
        guard minutes >= minBreakMinutes else { return nil }

        let endHour = calendar.component(.hour, from: gapEnd)
        if minutes >= minSleepHours * 60 && wakeEndHours.contains(endHour) {
            return .wokeUp
        }
        let busy = StatsEngine.busyHours(events: events, from: gapStart, to: gapEnd) * 60
        if busy / minutes > maxBusyFraction { return nil }
        return .breakTaken
    }
}
