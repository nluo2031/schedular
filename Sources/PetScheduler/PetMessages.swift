import Foundation
import PetCore

/// What the pet says in its speech bubble. One short, supportive line (no guilt, DESIGN.md §3).
///
/// `line(...)` is a pure function of its inputs: no Store, no clock, no SwiftUI. That makes the
/// priority order easy to read and easy to check by hand with made-up inputs.
enum PetMessages {
    static let idleLines = [
        "Plan's looking good ✨",
        "I believe in you",
        "Drink some water 💧",
    ]
    /// How long each idle line stays up before the next one.
    static let idleRotationSeconds: TimeInterval = 180
    /// How far ahead "Up next" looks.
    static let upNextWindow: TimeInterval = 60 * 60

    /// - Parameters:
    ///   - blocks: planned blocks (any order).
    ///   - runningTaskID: the task whose session is running, if any.
    ///   - title: looks up a task's title by id.
    static func line(mood: PetMood, blocks: [PlannedBlock], runningTaskID: UUID?,
                     title: (UUID) -> String?, now: Date) -> String {
        // 1–2: body first. A wiped or hungry human shouldn't be nudged to work.
        switch mood {
        case .exhausted: return "I'm wiped. Break time? 🍵"
        case .hungry: return "Snack o'clock? 🍙"
        case .fine, .tired: break
        }

        let sorted = blocks.sorted { $0.start < $1.start }

        // 3–4: a block is happening right now.
        if let block = sorted.first(where: { $0.start <= now && now < $0.end }) {
            let name = title(block.taskID) ?? "Your task"
            if runningTaskID == block.taskID {
                let left = Fmt.duration(max(1, block.end.timeIntervalSince(now) / 60))
                return "Focus on \(name)! \(left) left 💪"
            }
            return "\(name) time! Tap ▶ when you start"
        }

        // 5: something starts soon.
        if let next = sorted.first(where: { $0.start > now && $0.start.timeIntervalSince(now) <= upNextWindow }) {
            return "Up next: \(title(next.taskID) ?? "a task") at \(Fmt.clock(next.start))"
        }

        // 6: tired, but nothing urgent.
        if mood == .tired { return "Kinda sleepy… go easy today 😴" }

        // 7: rotate idle lines slowly. Deriving the index from the clock (instead of a timer +
        // counter) keeps this pure, and the menu panel and desktop pet always agree.
        let slot = Int(now.timeIntervalSince1970 / idleRotationSeconds)
        return idleLines[slot % idleLines.count]
    }
}

/// Energy and hunger are hidden (DESIGN.md §10, 2026-12-23): the app is an autoplanner with a
/// pet that motivates you, and stats the app can't really know broke the immersion. The model
/// and its data are kept; flip this to bring the bars, check-ins and "Why?" back.
enum PetFeatures {
    static let showStats = false
}

extension Store {
    /// The pet's mood. With stats hidden it stays happy, so it never claims to know you're
    /// hungry or tired.
    func petMood(now: Date) -> PetMood {
        PetFeatures.showStats ? stats(now: now).mood : .fine
    }

    /// Glue: feeds the pure function from live store state. Takes `mood` because callers
    /// have usually just computed stats already.
    func petLine(mood: PetMood, now: Date) -> String {
        PetMessages.line(mood: mood,
                         blocks: plan?.blocks ?? [],
                         runningTaskID: activeSession?.taskID,
                         title: { self.task($0)?.title },
                         now: now)
    }
}
