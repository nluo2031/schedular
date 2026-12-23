import Foundation

/// Predicts how long a task will really take (DESIGN.md §5).
///
/// Order of precedence for the app's own prediction:
///   recurring → calibration → regression → multiplier → 1.5× fallback.
/// What gets scheduled: per-task override > recurring default > the app's prediction.
/// Overrides and defaults replace what gets scheduled but never the app's prediction
/// (and never the training data: History doesn't read them).
public enum Estimator {
    /// Partial-pooling strength: a tag needs about `k` finished tasks before its own
    /// data counts as much as the global prior.
    public static let shrinkageK: Double = 5
    /// Calibration phase length.
    public static let calibrationDays: Double = 14
    /// Calibration schedules tight blocks on purpose (fights Parkinson's law).
    public static let calibrationFactor: Double = 0.75
    /// Finished tasks needed before the regression is trusted over the multiplier.
    public static let regressionMinHistory = 15
    /// Below this, all guesses are (nearly) equal and the slope b is undefined.
    public static let minLogGuessVariance: Double = 1e-6
    /// With zero history after calibration, assume the planning fallacy: +50%.
    public static let noHistoryFactor: Double = 1.5
    /// How many recent instances of a recurring task to average.
    public static let recurringWindow = 3
    /// Never predict less than this.
    public static let minMinutes: Double = 1

    public static func predict(task: PetTask, data: AppData, now: Date) -> Prediction {
        let history = History(data: data, excluding: task.id)
        let (raw, source) = appPrediction(task: task, data: data, history: history, now: now)
        let app = max(minMinutes, raw)
        if let o = task.overrideMinutes {
            return Prediction(minutes: o, source: .override, appMinutes: app)
        }
        if let d = recurringDefault(task: task, data: data) {
            return Prediction(minutes: d, source: .recurringDefault, appMinutes: app)
        }
        return Prediction(minutes: app, source: source, appMinutes: app)
    }

    /// My "change default" duration for this task's title. Recurring tasks only, matched by
    /// normalized title like the recurring branch below.
    public static func recurringDefault(task: PetTask, data: AppData) -> Double? {
        task.isRecurring ? data.recurringDefaults?[normalize(task.title)] : nil
    }

    static func appPrediction(task: PetTask, data: AppData, history: History,
                              now: Date) -> (Double, PredictionSource) {
        let guess = task.guessMinutes

        // 1. Recurring: same task every week, so its own recent actuals beat any model.
        if task.isRecurring {
            let key = normalize(task.title)
            let same = history.items
                .filter { $0.isRecurring && $0.titleKey == key }
                .sorted { $0.completedAt > $1.completedAt }
                .prefix(recurringWindow)
            if !same.isEmpty {
                return (same.map(\.actual).reduce(0, +) / Double(same.count), .recurring)
            }
        }

        // 2. Calibration: until the 14 days are up or I end it manually.
        if isCalibrating(data: data, now: now) {
            return (guess * calibrationFactor, .calibration)
        }

        let tags = normalizedTags(task.tags)

        // 3. Regression, once there's enough data and the guesses actually vary.
        if guess > 0, history.items.count >= regressionMinHistory,
           let fit = Regression.fit(history.items) {
            let offset = mean(tags.map { fit.tagOffset(tag: $0, history: history.items, k: shrinkageK) }) ?? 0
            return (exp(fit.predictLog(guess: guess) + offset), .regression)
        }

        // 4. Blended multiplier.
        if !history.items.isEmpty {
            let logOverall = mean(history.items.map(\.logRatio))!
            let blended: Double
            if tags.isEmpty {
                blended = logOverall
            } else {
                blended = mean(tags.map { tag in
                    let r = history.items.filter { $0.tags.contains(tag) }.map(\.logRatio)
                    let n = Double(r.count)
                    // n = 0 → pure overall. As n grows the tag's own average takes over.
                    let logTag = mean(r) ?? 0
                    return (shrinkageK * logOverall + n * logTag) / (shrinkageK + n)
                })!
            }
            return (guess * exp(blended), .multiplier)
        }

        // 5. Nothing learned yet.
        return (guess * noHistoryFactor, .multiplier)
    }

    public static func isCalibrating(data: AppData, now: Date) -> Bool {
        data.calibrationEndedAt == nil
            && now < data.calibrationStart.addingTimeInterval(calibrationDays * 86_400)
    }

    // MARK: - History

    /// One finished task usable as training data.
    struct Item {
        let id: UUID
        let titleKey: String
        let tags: Set<String>
        let isRecurring: Bool
        let completedAt: Date
        let guess: Double
        let actual: Double
        var logGuess: Double { Foundation.log(guess) }
        var logActual: Double { Foundation.log(actual) }
        /// Averaging ratios in log space = geometric mean. A 4× overrun and a 0.25×
        /// underrun cancel out, and one disaster task can't drag the average as far.
        var logRatio: Double { logActual - logGuess }
    }

    /// Completed tasks with a positive guess and positive recorded time.
    struct History {
        let items: [Item]

        init(data: AppData, excluding excludedID: UUID) {
            // Only finished sessions count; a running one isn't a real measurement yet.
            var actualByTask: [UUID: Double] = [:]
            for s in data.sessions {
                guard let end = s.end else { continue }
                actualByTask[s.taskID, default: 0] += end.timeIntervalSince(s.start) / 60
            }
            items = data.tasks.compactMap { t in
                guard t.id != excludedID, let done = t.completedAt, t.guessMinutes > 0,
                      let actual = actualByTask[t.id], actual > 0 else { return nil }
                return Item(id: t.id, titleKey: normalize(t.title), tags: Set(normalizedTags(t.tags)),
                            isRecurring: t.isRecurring, completedAt: done,
                            guess: t.guessMinutes, actual: actual)
            }
        }
    }

    // MARK: - Regression

    /// OLS fit of log(actual) = a + b·log(guess).
    /// b ≈ how my error scales with task size (b < 1: I overestimate big tasks relatively less);
    /// a ≈ fixed overhead. The plain multiplier is the special case b = 1.
    struct Regression {
        let a: Double
        let b: Double

        /// Returns nil when all guesses are (almost) the same: var(x) ≈ 0 means no slope.
        static func fit(_ items: [Item]) -> Regression? {
            let xs = items.map(\.logGuess), ys = items.map(\.logActual)
            guard let mx = mean(xs), let my = mean(ys) else { return nil }
            let n = Double(xs.count)
            let varX = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) } / n
            guard varX > Estimator.minLogGuessVariance else { return nil }
            let covXY = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / n
            let b = covXY / varX
            return Regression(a: my - b * mx, b: b)
        }

        func predictLog(guess: Double) -> Double { a + b * log(guess) }

        /// How far this tag's tasks sit above/below the global line, on average.
        /// Dividing by (n + k) instead of n shrinks it toward 0 (= "no different from
        /// global") until the tag has several data points: partial pooling.
        func tagOffset(tag: String, history: [Item], k: Double) -> Double {
            let residuals = history.filter { $0.tags.contains(tag) }
                .map { $0.logActual - predictLog(guess: $0.guess) }
            return residuals.reduce(0, +) / (Double(residuals.count) + k)
        }
    }
}

// MARK: - Small helpers

func mean(_ xs: [Double]) -> Double? {
    xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count)
}

/// Titles/tags are compared case-insensitively and ignoring surrounding whitespace,
/// so "Reading " and "reading" are the same tag.
func normalize(_ s: String) -> String {
    s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

/// Normalized, de-duplicated, empty tags dropped (order preserved).
func normalizedTags(_ tags: [String]) -> [String] {
    var seen = Set<String>()
    return tags.map(normalize).filter { !$0.isEmpty && seen.insert($0).inserted }
}
