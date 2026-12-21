import Foundation

/// Computes the pet's Energy, Hunger and mood (DESIGN.md §6).
///
/// Energy is *defined* as the energy rating (1...5) I'd give right now, mapped onto 0...100.
/// Before there are enough check-ins we use hand-picked default rates; after that we fit
/// my personal rates by linear regression on the check-ins.
public enum StatsEngine {
    // MARK: Tunables

    /// A .wokeUp event older than this isn't "today's" wake-up.
    public static let wakeLookbackHours: Double = 20
    /// Assumed wake-up time when no .wokeUp event was logged.
    public static let defaultWakeHour = 7

    // Default energy model (points per unit).
    public static let defaultEnergyStart: Double = 100
    public static let drainPerAwakeHour: Double = 3.75  // 16 awake hours → 40 = "tired"
    public static let drainPerHardHour: Double = 4
    public static let drainPerEasyHour: Double = 1.5
    public static let restorePerBreak: Double = 5
    /// Classes and meetings drain energy too (sitting in lecture isn't rest).
    public static let drainPerBusyHour: Double = 2.5
    /// Breaks beyond this don't keep adding energy in the default model.
    public static let maxCountedBreaks = 6

    /// Check-ins needed before the fitted model replaces the defaults.
    public static let minCheckInsForFit = 20
    /// Ridge penalty on the non-intercept coefficients; keeps the 6×6 system solvable
    /// when a feature barely varies (e.g. I never log easy work).
    public static let ridgeLambda: Double = 0.1

    /// Hunger goes from 100 to 0 over this many hours without a meal.
    public static let hoursUntilStarving: Double = 6

    // Mood thresholds (on the 0...100 scales).
    public static let exhaustedBelow: Double = 20
    public static let hungryBelow: Double = 30
    public static let tiredBelow: Double = 40

    // MARK: Compute

    public static func compute(data: AppData, now: Date, events: [FixedEvent] = []) -> PetStats {
        let f = features(data: data, at: now, events: events)
        var reasons = [
            String(format: "awake %.1fh", f.awakeHours),
            String(format: "%.1fh hard work today", f.hardHours),
            String(format: "%.1fh easy work today", f.easyHours),
            "\(Int(f.breaks)) break\(Int(f.breaks) == 1 ? "" : "s")",
        ]
        if f.busyHours > 0 {
            reasons.append(String(format: "%.1fh in classes/meetings", f.busyHours))
        }

        // Energy
        let checkIns = data.energyCheckIns.filter { $0.at <= now }
        let energy: Double
        if checkIns.count >= minCheckInsForFit, let model = EnergyModel.fit(checkIns: checkIns, data: data) {
            energy = model.energy(f)
            reasons.append("model: fitted on \(checkIns.count) check-ins")
        } else {
            energy = defaultEnergy(f)
            reasons.append("model: default (\(checkIns.count)/\(minCheckInsForFit) check-ins)")
        }

        // Hunger: purely time-based, no fitting. Eating can't be detected, so instead of making
        // me log every meal, assume I eat at my usual meal times; a logged meal also counts.
        let loggedMeal = data.events
            .filter { $0.kind == .meal && $0.at <= now && $0.at >= f.dayStart }
            .map(\.at).max()
        let assumedMeal = lastAssumedMeal(hours: data.assumedMealHours ?? AppData.defaultMealHours,
                                          dayStart: f.dayStart, now: now)
        let lastMeal = [loggedMeal, assumedMeal].compactMap { $0 }.max()
        let hoursSinceMeal = now.timeIntervalSince(lastMeal ?? f.dayStart) / 3600
        let hunger = clamp(100 - 100 * hoursSinceMeal / hoursUntilStarving, 0, 100)
        let mealNote = lastMeal == nil ? "since waking, no meal yet"
            : (lastMeal == loggedMeal ? "since last meal" : "since usual mealtime")
        reasons.append(String(format: "%.1fh ", hoursSinceMeal) + mealNote)
        let autoCount = data.events.filter { $0.auto == true && $0.at >= f.dayStart && $0.at <= now }.count
        if autoCount > 0 { reasons.append("\(autoCount) auto-detected (wake/breaks from Mac idle time)") }

        return PetStats(energy: energy, hunger: hunger, mood: mood(energy: energy, hunger: hunger),
                        reasons: reasons)
    }

    /// Latest usual mealtime in [dayStart, now], checking today and yesterday.
    static func lastAssumedMeal(hours: [Double], dayStart: Date, now: Date,
                                calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        let candidates = [today, calendar.date(byAdding: .day, value: -1, to: today)!].flatMap { day in
            hours.map { day.addingTimeInterval($0 * 3600) }
        }
        return candidates.filter { $0 >= dayStart && $0 <= now }.max()
    }

    /// Precedence: exhausted > hungry > tired > fine. A collapsing pet should look
    /// collapsed even if it's also hungry; hunger is easy to fix, so it beats mild tiredness.
    public static func mood(energy: Double, hunger: Double) -> PetMood {
        if energy < exhaustedBelow { return .exhausted }
        if hunger < hungryBelow { return .hungry }
        if energy < tiredBelow { return .tired }
        return .fine
    }

    public static func defaultEnergy(_ f: Features) -> Double {
        let e = defaultEnergyStart
            - drainPerAwakeHour * f.awakeHours
            - drainPerHardHour * f.hardHours
            - drainPerEasyHour * f.easyHours
            - drainPerBusyHour * f.busyHours
            + restorePerBreak * min(f.breaks, Double(maxCountedBreaks))
        return clamp(e, 0, 100)
    }

    // MARK: Features

    public struct Features: Sendable, Equatable {
        public var dayStart: Date
        public var awakeHours: Double
        public var hardHours: Double
        public var easyHours: Double
        public var breaks: Double
        /// Hours of (non-all-day) calendar events since dayStart, overlaps merged.
        public var busyHours: Double = 0

        /// Regression input row, with a leading 1 for the intercept.
        var row: [Double] { [1, awakeHours, hardHours, easyHours, breaks, busyHours] }
    }

    /// Latest .wokeUp in the last 20h before `t`; else 07:00 today (or yesterday if before 07:00).
    public static func dayStart(data: AppData, at t: Date, calendar: Calendar = .current) -> Date {
        let lookback = t.addingTimeInterval(-wakeLookbackHours * 3600)
        if let woke = data.events
            .filter({ $0.kind == .wokeUp && $0.at <= t && $0.at > lookback })
            .map(\.at).max() {
            return woke
        }
        let sevenToday = calendar.date(bySettingHour: defaultWakeHour, minute: 0, second: 0, of: t)!
        return t < sevenToday ? calendar.date(byAdding: .day, value: -1, to: sevenToday)! : sevenToday
    }

    /// The same features are computed "as of" any moment, so a past check-in sees only
    /// what had happened by the time I tapped it.
    public static func features(data: AppData, at t: Date, events: [FixedEvent] = [], calendar: Calendar = .current) -> Features {
        let start = dayStart(data: data, at: t, calendar: calendar)
        let difficulty = Dictionary(data.tasks.map { ($0.id, $0.difficulty) }, uniquingKeysWith: { a, _ in a })
        var hard = 0.0, easy = 0.0
        for s in data.sessions {
            // Clip to [dayStart, t]; a running session counts up to t.
            let lo = max(s.start, start), hi = min(s.end ?? t, t)
            guard hi > lo else { continue }
            let h = hi.timeIntervalSince(lo) / 3600
            // Sessions whose task was deleted: treat as hard (the task default).
            if difficulty[s.taskID] == .easy { easy += h } else { hard += h }
        }
        let breaks = data.events.filter { $0.kind == .breakTaken && $0.at >= start && $0.at <= t }.count
        return Features(dayStart: start, awakeHours: max(0, t.timeIntervalSince(start) / 3600),
                        hardHours: hard, easyHours: easy, breaks: Double(breaks),
                        busyHours: busyHours(events: events, from: start, to: t))
    }

    /// Total hours of non-all-day events inside [from, to]. Events are clipped to the window
    /// and overlapping ones merged first, so double-booked time counts once.
    public static func busyHours(events: [FixedEvent], from: Date, to: Date) -> Double {
        let spans = events
            .filter { !$0.isAllDay }
            .map { (max($0.start, from), min($0.end, to)) }
            .filter { $0.0 < $0.1 }
            .sorted { $0.0 < $1.0 }
        var total = 0.0
        var current: (Date, Date)?
        for s in spans {
            if let c = current, s.0 <= c.1 {
                current = (c.0, max(c.1, s.1))
            } else {
                if let c = current { total += c.1.timeIntervalSince(c.0) }
                current = s
            }
        }
        if let c = current { total += c.1.timeIntervalSince(c.0) }
        return total / 3600
    }

    // MARK: Fitted model

    /// rating ≈ β0 + β1·awake + β2·hard + β3·easy + β4·breaks + β5·busy
    ///
    /// busy comes from each check-in's stored `busyHours` (captured when I tapped it), because
    /// past calendar events aren't available at fit time. Old check-ins without it count as 0.
    ///
    /// Caveat (confounding): breaks are not randomly assigned. I take breaks *because* I'm
    /// tired, so days with many breaks are often low-energy days and β4 may come out
    /// negative even though a break helps. The regression measures correlation, not the
    /// causal effect of a break; don't read β4 as "breaks drain energy".
    public struct EnergyModel: Sendable {
        public var beta: [Double]

        public static func fit(checkIns: [EnergyCheckIn], data: AppData,
                               lambda: Double = ridgeLambda) -> EnergyModel? {
            let rows = checkIns.map { c -> [Double] in
                var f = features(data: data, at: c.at)
                f.busyHours = c.busyHours ?? 0
                return f.row
            }
            let ys = checkIns.map { Double($0.rating) }
            // Normal equations: (XᵀX + λI') β = Xᵀy, where I' skips the intercept
            // (penalizing the intercept would bias the average rating toward 0).
            let p = 6
            var xtx = Array(repeating: Array(repeating: 0.0, count: p), count: p)
            var xty = Array(repeating: 0.0, count: p)
            for (x, y) in zip(rows, ys) {
                for i in 0..<p {
                    xty[i] += x[i] * y
                    for j in 0..<p { xtx[i][j] += x[i] * x[j] }
                }
            }
            for i in 1..<p { xtx[i][i] += lambda }
            guard let beta = solve(xtx, xty) else { return nil }
            return EnergyModel(beta: beta)
        }

        public func rating(_ f: Features) -> Double {
            zip(beta, f.row).reduce(0) { $0 + $1.0 * $1.1 }
        }

        /// Predicted rating clamped to 1...5, then mapped 1→0, 5→100.
        public func energy(_ f: Features) -> Double {
            (clamp(rating(f), 1, 5) - 1) / 4 * 100
        }
    }

    /// Solves A·x = b by Gaussian elimination with partial pivoting. Nil if singular.
    static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        let n = b.count
        var m = a, v = b
        for col in 0..<n {
            // Pivot on the largest entry in this column for numerical stability.
            let pivot = (col..<n).max { abs(m[$0][col]) < abs(m[$1][col]) }!
            guard abs(m[pivot][col]) > 1e-12 else { return nil }
            m.swapAt(col, pivot); v.swapAt(col, pivot)
            for r in (col + 1)..<n {
                let factor = m[r][col] / m[col][col]
                for c in col..<n { m[r][c] -= factor * m[col][c] }
                v[r] -= factor * v[col]
            }
        }
        // Back-substitution.
        var x = Array(repeating: 0.0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = v[r]
            for c in (r + 1)..<n { s -= m[r][c] * x[c] }
            x[r] = s / m[r][r]
        }
        return x
    }
}

func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
    min(hi, max(lo, x))
}
