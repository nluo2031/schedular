import Foundation

/// Scheduler v1: greedy earliest-deadline-first (DESIGN.md §7).
///
/// How it works:
///   1. Sort open tasks: due tasks by deadline (ties: hard before easy, then oldest first),
///      then tasks with no due date, oldest first.
///   2. Free time = each day's [dayStartHour, dayEndHour) window (dayEndHour may pass 24, e.g.
///      26 = 2am: that time still belongs to the evening's "plan day"), minus fixed events padded by
///      `gapMinutes` on both sides, starting no earlier than `now` rounded up to 5 minutes.
///   3. Take tasks one at a time, in that order, and put each into the *earliest* free time
///      before its deadline, in chunks of at most `maxBlockMinutes`, respecting the daily
///      hard-work cap. A task is never revisited once placed (that's what makes it greedy).
///   4. Whatever doesn't fit before the deadline becomes a warning, never a block after it.
///
/// Known weakness: greedy is not optimal once the daily cap is involved. EDF + "earliest slot"
/// assumes all free minutes are interchangeable, but with a cap they aren't: a minute on a day
/// whose hard budget is still open is worth more to a hard task than to an easy one.
/// Example (gap 0, cap 2h/day hard): free Mon 9–12 and Tue 9–14. Easy E (2h) due Tue 14:00,
/// hard H (4h) due Tue 23:00. EDF places E first, in its earliest slot, Mon 9–11. H then gets
/// only Mon 11–12 (1h) + Tue 9–11 (2h, cap) = 3h, 1h short → warning. But a schedule exists:
/// H Mon 9–11 + Tue 9–11, E Tue 11–13. Greedy fails because placing E "as early as possible"
/// burned the one slot H could use, while E could have used time H couldn't (Tue after the cap).
/// Fixes for later: place capped work first / latest-slot placement for flexible tasks, local
/// search over orderings, or a real constraint solver (DESIGN.md §7 "Later").
public enum Scheduler {
    /// Work smaller than this isn't worth a block.
    public static let minRemainderMinutes: Double = 5
    /// `now` is rounded up to a multiple of this before planning.
    public static let startRoundingMinutes = 5

    public static func plan(data: AppData, events: [FixedEvent], settings: PlanSettings,
                            now: Date, calendar: Calendar = .current) -> Plan {
        let eps = 1e-6
        let planStart = roundUp(now, minutes: startRoundingMinutes, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        let horizonDays = max(0, settings.horizonDays)
        let horizonEnd = calendar.date(byAdding: .day, value: horizonDays, to: today)!
        let gap = max(0, settings.gapMinutes) * 60
        // A day that ends after midnight (dayEndHour 26 = 2am) owns those small hours: for the
        // hard-work cap, 1am counts toward the evening before. Shifting times back by the
        // overflow before taking startOfDay does that; with no overflow nothing changes.
        let overflow = TimeInterval(max(0, settings.dayEndHour - 24)) * 3600
        func planDay(_ t: Date) -> Date { calendar.startOfDay(for: t.addingTimeInterval(-overflow)) }

        // --- Free time: day windows minus padded events. With overflow, yesterday's window can
        // still be open now (it's 00:30 and the day ends at 2am), so start from day -1.
        var free: [Span] = []
        for i in (overflow > 0 ? -1 : 0)..<horizonDays {
            let day = calendar.date(byAdding: .day, value: i, to: today)!
            guard let lo = time(day, hour: settings.dayStartHour, calendar: calendar),
                  let hi = time(day, hour: settings.dayEndHour, calendar: calendar) else { continue }
            let s = Span(start: max(lo, planStart), end: hi)
            if s.end > s.start { free.append(s) }
        }
        for e in events where !e.isAllDay {
            free = subtract(free, Span(start: e.start.addingTimeInterval(-gap), end: e.end.addingTimeInterval(gap)))
        }

        // --- Hard minutes already tracked per day (clipped to the day; running counts to now).
        let difficulty = Dictionary(data.tasks.map { ($0.id, $0.difficulty) }, uniquingKeysWith: { a, _ in a })
        var hardUsed: [Date: Double] = [:]
        for s in data.sessions where difficulty[s.taskID] != .easy { // deleted task → hard, like StatsEngine
            let start = s.start.addingTimeInterval(-overflow)
            let end = (s.end ?? max(now, s.start)).addingTimeInterval(-overflow)
            var day = calendar.startOfDay(for: start)
            while day < end {
                let next = calendar.date(byAdding: .day, value: 1, to: day)!
                let lo = max(start, day), hi = min(end, next)
                if hi > lo { hardUsed[day, default: 0] += hi.timeIntervalSince(lo) / 60 }
                day = next
            }
        }

        // --- Tasks to plan, with remaining minutes.
        var tracked: [UUID: Double] = [:]
        for s in data.sessions { tracked[s.taskID, default: 0] += max(0, s.minutes(now: now)) }
        let todo: [(task: PetTask, remaining: Double)] = data.tasks
            .filter { $0.completedAt == nil }
            .compactMap { t in
                let r = Estimator.predict(task: t, data: data, now: now).minutes - (tracked[t.id] ?? 0)
                return r < minRemainderMinutes ? nil : (t, r.rounded())
            }
            .sorted { a, b in taskOrder(a.task, b.task) }

        let maxBlock = max(minRemainderMinutes, settings.maxBlockMinutes)
        let minBlock = max(minRemainderMinutes, settings.minBlockMinutes)
        var blocks: [PlannedBlock] = []
        var warnings: [PlanWarning] = []

        for (task, total) in todo {
            let isHard = task.difficulty == .hard
            let overdue = task.due.map { $0 < now } ?? false
            let limit = (task.due.map { overdue ? horizonEnd : min($0, horizonEnd) }) ?? horizonEnd
            var remaining = total
            var capBit = false
            var chunk = 0

            placing: while remaining >= minRemainderMinutes - eps {
                for f in free {
                    if f.start >= limit { break }
                    let fitMinutes = min(f.end, limit).timeIntervalSince(f.start) / 60
                    var avail = fitMinutes
                    let day = planDay(f.start)
                    if isHard {
                        let capLeft = (settings.maxHardMinutesPerDay - (hardUsed[day] ?? 0)).rounded(.down)
                        if capLeft < min(fitMinutes, remaining, maxBlock) - eps { capBit = true }
                        avail = min(avail, capLeft)
                    }
                    let len = min(remaining, maxBlock, avail)
                    let isFinal = len >= remaining - eps
                    guard len >= minRemainderMinutes - eps, isFinal || len >= minBlock - eps else { continue }

                    let end = f.start.addingTimeInterval(len * 60)
                    blocks.append(PlannedBlock(id: blockID(task.id, chunk), taskID: task.id, start: f.start, end: end))
                    chunk += 1
                    free = subtract(free, Span(start: f.start.addingTimeInterval(-gap), end: end.addingTimeInterval(gap)))
                    if isHard { hardUsed[day, default: 0] += len }
                    remaining -= len
                    // A crumb under 5 min left by chunking isn't worth a block (or a warning).
                    if remaining < minRemainderMinutes - eps { remaining = 0 }
                    continue placing
                }
                break // nothing else fits
            }

            let short = remaining >= minRemainderMinutes - eps ? remaining : 0
            if overdue, let due = task.due {
                var msg = "\(task.title) was due \(formatDate(due, calendar: calendar)). No stress: I've planned it as soon as I could."
                if short > 0 { msg += " (\(formatMinutes(short)) still doesn't fit this week.)" }
                warnings.append(PlanWarning(taskID: task.id, message: msg))
            } else if short > 0, let due = task.due, due <= horizonEnd {
                // Due dates past the horizon don't warn: those days just aren't planned yet.
                let why = isHard && capBit
                    ? " within your \(formatMinutes(settings.maxHardMinutesPerDay))/day hard-work cap"
                    : " around your calendar"
                let fixes = isHard && capBit ? "Move the deadline, raise the cap, or trim the task?"
                                             : "Move the deadline or trim the task?"
                warnings.append(PlanWarning(taskID: task.id, message:
                    "Can't fit all of \(task.title) before \(formatDate(due, calendar: calendar))\(why) (\(formatMinutes(short)) short). \(fixes)"))
            }
        }

        blocks.sort { ($0.start, $0.end) < ($1.start, $1.end) }
        return Plan(blocks: blocks, warnings: warnings, createdAt: now)
    }

    // MARK: - Helpers

    struct Span { var start: Date; var end: Date }

    /// Removes `busy` from every free span, keeping the pieces on either side.
    static func subtract(_ free: [Span], _ busy: Span) -> [Span] {
        var out: [Span] = []
        for f in free {
            if busy.end <= f.start || busy.start >= f.end { out.append(f); continue }
            if busy.start > f.start { out.append(Span(start: f.start, end: busy.start)) }
            if busy.end < f.end { out.append(Span(start: busy.end, end: f.end)) }
        }
        return out
    }

    /// EDF: due first (earliest due; ties hard before easy, then oldest), then no-due by age.
    static func taskOrder(_ a: PetTask, _ b: PetTask) -> Bool {
        switch (a.due, b.due) {
        case let (da?, db?) where da != db: return da < db
        case (_?, nil): return true
        case (nil, _?): return false
        default: break
        }
        if a.due != nil, a.difficulty != b.difficulty { return a.difficulty == .hard }
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        return a.id.uuidString < b.id.uuidString
    }

    /// Local time `hour`:00 on `day`; 24 and up run into the next day (26 = 2am next day).
    static func time(_ day: Date, hour: Int, calendar: Calendar) -> Date? {
        let h = min(max(hour, 0), 47)
        if h >= 24 {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            return calendar.date(bySettingHour: h - 24, minute: 0, second: 0, of: next)
        }
        return calendar.date(bySettingHour: h, minute: 0, second: 0, of: day)
    }

    static func roundUp(_ t: Date, minutes: Int, calendar: Calendar) -> Date {
        let c = calendar.dateComponents([.minute, .second, .nanosecond], from: t)
        let into = Double((c.minute ?? 0) % minutes) * 60 + Double(c.second ?? 0)
            + Double(c.nanosecond ?? 0) / 1e9
        return into < 1e-3 ? t.addingTimeInterval(-into) : t.addingTimeInterval(Double(minutes) * 60 - into)
    }

    /// Stable block IDs (task ID with the chunk index mixed into the last bytes), so replanning
    /// the same inputs gives an identical Plan and the UI can diff blocks.
    static func blockID(_ task: UUID, _ index: Int) -> UUID {
        var u = task.uuid
        u.14 ^= UInt8((index >> 8) & 0xFF)
        u.15 ^= UInt8(index & 0xFF)
        u.13 ^= 0xB1 // so chunk 0 isn't the task's own ID
        return UUID(uuid: u)
    }

    /// 80 → "1h20", 120 → "2h", 45 → "45m".
    public static func formatMinutes(_ m: Double) -> String {
        let total = Int(m.rounded())
        let h = total / 60, r = total % 60
        if h == 0 { return "\(r)m" }
        return r == 0 ? "\(h)h" : String(format: "%dh%02d", h, r)
    }

    /// "Thu 11:59 PM", in the calendar's time zone.
    static func formatDate(_ d: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE h:mm a"
        return f.string(from: d)
    }
}
