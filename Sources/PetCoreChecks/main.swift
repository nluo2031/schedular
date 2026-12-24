import Foundation
import PetCore

// Minimal check harness (XCTest/swift-testing need full Xcode).
// Run: swift run --scratch-path .build-core PetCoreChecks

var passed = 0
var failures: [String] = []

func check(_ cond: Bool, _ name: String) {
    if cond { passed += 1 } else { failures.append(name); print("FAIL: \(name)") }
}

func approx(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }

func checkApprox(_ a: Double, _ b: Double, _ name: String, tol: Double = 1e-6) {
    check(approx(a, b, tol), "\(name) (got \(a), want \(b))")
}

let cal = Calendar.current
func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

// Fixed "now", well past calibration unless a test says otherwise.
let now = date(2027, 3, 10, 12)

/// AppData with calibration already over (started 30 days ago).
func learnedData() -> AppData {
    var d = AppData()
    d.calibrationStart = now.addingTimeInterval(-30 * 86_400)
    return d
}

/// Adds a completed task with exactly `actual` minutes of finished sessions.
@discardableResult
func addDone(_ d: inout AppData, title: String = "t", tags: [String] = [], guess: Double,
             actual: Double, recurring: Bool = false, completed: Date = now.addingTimeInterval(-86_400)) -> PetTask {
    let t = PetTask(title: title, tags: tags, guessMinutes: guess, isRecurring: recurring,
                    createdAt: completed.addingTimeInterval(-86_400), completedAt: completed)
    d.tasks.append(t)
    let start = completed.addingTimeInterval(-actual * 60)
    d.sessions.append(WorkSession(taskID: t.id, start: start, end: completed))
    return t
}

// MARK: - Estimator

print("— Estimator")

do { // Override: schedules the override, but still reports what the app thinks.
    var d = learnedData()
    var t = PetTask(title: "x", guessMinutes: 40)
    t.overrideMinutes = 25
    d.tasks.append(t)
    let p = Estimator.predict(task: t, data: d, now: now)
    check(p.source == .override, "override source")
    checkApprox(p.minutes, 25, "override minutes")
    checkApprox(p.appMinutes, 60, "override appMinutes = 1.5x with no history")
}

do { // Override kinds: just this once (per task) > change default (recurring title) > app.
    var d = learnedData()
    for a in [30.0, 40, 50] { addDone(&d, title: "Lab Report", guess: 30, actual: a, recurring: true) }
    d.recurringDefaults = ["lab report": 90]

    var t = PetTask(title: " LAB report", guessMinutes: 30, isRecurring: true)
    let pd = Estimator.predict(task: t, data: d, now: now)
    check(pd.source == .recurringDefault, "default source (title normalized)")
    checkApprox(pd.minutes, 90, "default minutes")
    checkApprox(pd.appMinutes, 40, "default keeps appMinutes = recurring avg")

    t.overrideMinutes = 20
    let po = Estimator.predict(task: t, data: d, now: now)
    check(po.source == .override, "override beats default")
    checkApprox(po.minutes, 20, "override minutes over default")
    checkApprox(po.appMinutes, 40, "override keeps appMinutes")

    let oneOff = PetTask(title: "Lab Report", guessMinutes: 30, isRecurring: false)
    check(Estimator.predict(task: oneOff, data: d, now: now).source != .recurringDefault, "default ignores one-offs")

    // Defaults/overrides are never training data: finished tasks train on actual time only.
    var bare = d; bare.recurringDefaults = nil
    d.tasks[0].overrideMinutes = 5 // an override on a finished history task
    checkApprox(Estimator.predict(task: t, data: d, now: now).appMinutes, 40, "history ignores overrides (still avg of actuals)")
    checkApprox(Estimator.predict(task: oneOff, data: d, now: now).minutes,
                Estimator.predict(task: oneOff, data: bare, now: now).minutes, "learned prediction unaffected by defaults")
}

MainActor.assumeIsolated { // Store: change default applies to this and future instances.
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("petcorechecks-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let store = Store(fileURL: url)
    let a = store.addTask(title: "Weekly Reading", guessMinutes: 30, isRecurring: true)
    store.setOverride(taskID: a.id, minutes: 15)
    store.setRecurringDefault(taskID: a.id, minutes: 45)
    let a2 = store.task(a.id)!
    check(a2.overrideMinutes == nil, "setting a default clears this task's override")
    check(store.prediction(for: a2, now: now).source == .recurringDefault, "store: default active")
    let b = store.addTask(title: "weekly reading ", guessMinutes: 30, isRecurring: true)
    checkApprox(store.prediction(for: b, now: now).minutes, 45, "default applies to a new instance")
    let c = store.addTask(title: "Weekly Reading", guessMinutes: 30)
    store.setRecurringDefault(taskID: c.id, minutes: 99)
    checkApprox(store.recurringDefault(for: b) ?? 0, 45, "one-off can't set a default")
    // Persisted, and reloads.
    checkApprox(Store(fileURL: url).recurringDefault(for: b) ?? 0, 45, "default persists")
    store.setRecurringDefault(taskID: b.id, minutes: nil)
    check(store.recurringDefault(for: a2) == nil, "clear default (for every instance)")
    check(store.prediction(for: b, now: now).source != .recurringDefault, "cleared → app prediction")

    // Old data.json without recurringDefaults still decodes (and keeps its tasks).
    let old = """
    {"tasks":[{"id":"\(UUID().uuidString)","title":"old","tags":[],"guessMinutes":30,"difficulty":"hard",
      "isRecurring":true,"createdAt":"2027-01-01T00:00:00Z"}],
     "sessions":[],"energyCheckIns":[],"events":[],"calibrationStart":"2027-01-01T00:00:00Z"}
    """
    try! Data(old.utf8).write(to: url)
    let loaded = Store(fileURL: url)
    check(loaded.data.tasks.count == 1 && loaded.data.recurringDefaults == nil, "old data without recurringDefaults decodes")
}

do { // No history after calibration → 1.5x.
    let d = learnedData()
    let p = Estimator.predict(task: PetTask(title: "x", guessMinutes: 40), data: d, now: now)
    check(p.source == .multiplier, "no history source")
    checkApprox(p.minutes, 60, "no history 1.5x")
}

do { // Calibration 0.75x, and its two ways of ending.
    var d = AppData()
    d.calibrationStart = now.addingTimeInterval(-3 * 86_400)
    let t = PetTask(title: "x", guessMinutes: 40)
    addDone(&d, guess: 10, actual: 30) // history exists but calibration wins
    let p = Estimator.predict(task: t, data: d, now: now)
    check(p.source == .calibration, "calibration source")
    checkApprox(p.minutes, 30, "calibration 0.75x")

    var byDate = d
    byDate.calibrationStart = now.addingTimeInterval(-14 * 86_400) // exactly 14 days → over
    check(Estimator.predict(task: t, data: byDate, now: now).source == .multiplier, "calibration ends at 14 days")
    let almost = now.addingTimeInterval(-14 * 86_400 + 60)
    byDate.calibrationStart = almost
    check(Estimator.predict(task: t, data: byDate, now: now).source == .calibration, "calibration still on at 13.99 days")

    var manual = d
    manual.calibrationEndedAt = now.addingTimeInterval(-60)
    let pm = Estimator.predict(task: t, data: manual, now: now)
    check(pm.source == .multiplier, "calibration ended manually")
    checkApprox(pm.minutes, 120, "after manual end uses multiplier (ratio 3)")
}

do { // Recurring: mean of last 3 actuals, matched by trimmed case-insensitive title.
    var d = AppData()
    d.calibrationStart = now // still calibrating: recurring must take precedence anyway
    for (i, a) in [10.0, 20, 30, 40].enumerated() {
        addDone(&d, title: "Weekly Reading", guess: 15, actual: a, recurring: true,
                completed: now.addingTimeInterval(Double(i - 10) * 86_400))
    }
    addDone(&d, title: "weekly reading", guess: 15, actual: 500, recurring: false) // not recurring: ignored
    let t = PetTask(title: "  weekly READING ", guessMinutes: 15, isRecurring: true)
    let p = Estimator.predict(task: t, data: d, now: now)
    check(p.source == .recurring, "recurring source")
    checkApprox(p.minutes, 30, "recurring last-3 mean")

    // A running session (end == nil) on a history task is ignored.
    d.sessions.append(WorkSession(taskID: d.tasks[3].id, start: now.addingTimeInterval(-6000)))
    checkApprox(Estimator.predict(task: t, data: d, now: now).minutes, 30, "running session ignored")

    let oneOff = PetTask(title: "Weekly Reading", guessMinutes: 20, isRecurring: false)
    check(Estimator.predict(task: oneOff, data: d, now: now).source == .calibration, "non-recurring task skips recurring")
}

do { // Multiplier blending, against hand-computed values.
    // pset ratios: 2, 2. reading ratio: 1. overall log mean = 2·ln2/3.
    var d = learnedData()
    addDone(&d, tags: ["pset"], guess: 60, actual: 120)
    addDone(&d, tags: ["PSet "], guess: 30, actual: 60)
    addDone(&d, tags: ["reading"], guess: 60, actual: 60)
    let ln2 = log(2.0)
    let logOverall = 2 * ln2 / 3

    let noTag = Estimator.predict(task: PetTask(title: "a", guessMinutes: 30), data: d, now: now)
    checkApprox(noTag.minutes, 30 * exp(logOverall), "multiplier no tags = overall geometric mean")

    // pset: (5·overall + 2·ln2) / 7 = ln2·16/21
    let pset = Estimator.predict(task: PetTask(title: "a", tags: ["pset"], guessMinutes: 30), data: d, now: now)
    check(pset.source == .multiplier, "multiplier source")
    checkApprox(pset.minutes, 30 * pow(2, 16.0 / 21), "multiplier pset blend")

    // reading: (5·overall + 1·0) / 6 = ln2·5/9; both tags → average in log space.
    let both = Estimator.predict(task: PetTask(title: "a", tags: ["pset", "reading"], guessMinutes: 30), data: d, now: now)
    checkApprox(both.minutes, 30 * pow(2, (16.0 / 21 + 5.0 / 9) / 2), "multiplier two-tag average")

    // Unknown tag: n = 0 → pure overall.
    let unk = Estimator.predict(task: PetTask(title: "a", tags: ["lab"], guessMinutes: 30), data: d, now: now)
    checkApprox(unk.minutes, 30 * exp(logOverall), "multiplier unseen tag = overall")

    // The task itself (if it were completed) is excluded from its own history.
    let self0 = d.tasks[0]
    let pSelf = Estimator.predict(task: self0, data: d, now: now)
    // remaining: pset ratio 2 (n=1), reading 1 → overall ln2/2; blend (5·ln2/2 + ln2)/6 = ln2·7/12
    checkApprox(pSelf.minutes, 60 * pow(2, 7.0 / 12), "predicted task excluded from history")
}

do { // Regression recovers a, b on exact synthetic data: actual = 1.2·guess^0.9.
    var d = learnedData()
    let guesses: [Double] = [10, 15, 20, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300, 360, 420, 480]
    for g in guesses { addDone(&d, guess: g, actual: 1.2 * pow(g, 0.9)) }
    let f = { (g: Double) in 1.2 * pow(g, 0.9) }
    let p50 = Estimator.predict(task: PetTask(title: "a", guessMinutes: 50), data: d, now: now)
    check(p50.source == .regression, "regression source at 16 tasks")
    checkApprox(p50.minutes, f(50), "regression prediction at 50", tol: 1e-6)
    checkApprox(Estimator.predict(task: PetTask(title: "a", guessMinutes: 1000), data: d, now: now).minutes,
                f(1000), "regression extrapolates at 1000", tol: 1e-6)
    // Slope from two predictions: b = Δlog(pred)/Δlog(guess).
    let pa = Estimator.predict(task: PetTask(title: "a", guessMinutes: 20), data: d, now: now).minutes
    let pb = Estimator.predict(task: PetTask(title: "a", guessMinutes: 200), data: d, now: now).minutes
    checkApprox(log(pb / pa) / log(10), 0.9, "regression b ≈ 0.9", tol: 1e-9)
    checkApprox(exp(log(pa) - 0.9 * log(20)), 1.2, "regression e^a ≈ 1.2", tol: 1e-9)

    // 14 tasks → still multiplier.
    var few = learnedData()
    for g in guesses.prefix(14) { addDone(&few, guess: g, actual: f(g)) }
    check(Estimator.predict(task: PetTask(title: "a", guessMinutes: 50), data: few, now: now).source == .multiplier,
          "14 tasks → multiplier")

    // All guesses equal → var(log guess) = 0 → falls back to multiplier.
    var flat = learnedData()
    for _ in 0..<16 { addDone(&flat, guess: 30, actual: 45) }
    let pf = Estimator.predict(task: PetTask(title: "a", guessMinutes: 30), data: flat, now: now)
    check(pf.source == .multiplier, "zero-variance guesses → multiplier")
    checkApprox(pf.minutes, 45, "zero-variance multiplier value")

    // Tag offset shrinkage. For 5 guesses add an "up" task at residual +0.3 and a "down"
    // task at −0.3. They're paired at the same x, so the OLS line is unchanged.
    for g in guesses.prefix(5) {
        addDone(&d, tags: ["up"], guess: g, actual: f(g) * exp(0.3))
        addDone(&d, tags: ["down"], guess: g, actual: f(g) * exp(-0.3))
    }
    // offset = 5·0.3 / (5 + 5) = 0.15 (half the raw mean residual).
    let up = Estimator.predict(task: PetTask(title: "a", tags: ["up"], guessMinutes: 50), data: d, now: now)
    checkApprox(up.minutes, f(50) * exp(0.15), "tag offset shrunk to 0.15", tol: 1e-6)
    let down = Estimator.predict(task: PetTask(title: "a", tags: ["down"], guessMinutes: 50), data: d, now: now)
    checkApprox(down.minutes, f(50) * exp(-0.15), "negative tag offset", tol: 1e-6)
    let mixed = Estimator.predict(task: PetTask(title: "a", tags: ["up", "down"], guessMinutes: 50), data: d, now: now)
    checkApprox(mixed.minutes, f(50), "offsets average across tags", tol: 1e-6)
    let unseen = Estimator.predict(task: PetTask(title: "a", tags: ["new"], guessMinutes: 50), data: d, now: now)
    checkApprox(unseen.minutes, f(50), "unseen tag offset = 0", tol: 1e-6)
}

do { // Clamp to ≥ 1 minute.
    var d = learnedData()
    addDone(&d, guess: 100, actual: 1)
    let p = Estimator.predict(task: PetTask(title: "a", guessMinutes: 10), data: d, now: now)
    checkApprox(p.minutes, 1, "clamped to 1 minute")
}

// MARK: - StatsEngine

print("— StatsEngine")

do { // Default model on a constructed day.
    var d = AppData()
    let day = { (h: Int, m: Int) in date(2027, 3, 10, h, m) }
    let hardT = PetTask(title: "pset", guessMinutes: 60, difficulty: .hard)
    let easyT = PetTask(title: "email", guessMinutes: 60, difficulty: .easy)
    d.tasks = [hardT, easyT]
    d.events.append(EventCheckIn(at: day(8, 0), kind: .wokeUp))
    d.sessions.append(WorkSession(taskID: hardT.id, start: date(2027, 3, 9, 22), end: day(1, 0))) // before wake: clipped out
    d.sessions.append(WorkSession(taskID: hardT.id, start: day(9, 0), end: day(12, 0)))         // 3h hard
    d.sessions.append(WorkSession(taskID: easyT.id, start: day(13, 0), end: day(14, 0)))        // 1h easy
    d.sessions.append(WorkSession(taskID: hardT.id, start: day(17, 0)))                         // running: 1h hard
    d.events.append(EventCheckIn(at: day(12, 30), kind: .breakTaken))
    d.events.append(EventCheckIn(at: day(15, 0), kind: .breakTaken))
    d.events.append(EventCheckIn(at: day(15, 0), kind: .meal))
    let t = day(18, 0)

    let f = StatsEngine.features(data: d, at: t)
    checkApprox(f.awakeHours, 10, "awake hours from wokeUp")
    checkApprox(f.hardHours, 4, "hard hours (clipped + running)")
    checkApprox(f.easyHours, 1, "easy hours")
    checkApprox(f.breaks, 2, "breaks")

    let s = StatsEngine.compute(data: d, now: t)
    // 100 − 3.75·10 − 4·4 − 1.5·1 + 5·2 = 55
    checkApprox(s.energy, 55, "default energy")
    checkApprox(s.hunger, 50, "hunger 3h after meal")
    check(s.mood == .fine, "mood fine")
    check(s.reasons.contains("model: default (0/20 check-ins)"), "reason: default model")
    check(s.reasons.contains("4.0h hard work today"), "reason: hard work")
    check(s.reasons.contains("2 breaks"), "reason: breaks")
    check(s.reasons.contains("3.0h since last meal"), "reason: meal")

    // Day start fallbacks: no wokeUp in last 20h → 07:00 today / yesterday.
    var noWake = d
    noWake.events.removeAll { $0.kind == .wokeUp }
    check(StatsEngine.dayStart(data: noWake, at: t) == day(7, 0), "dayStart default 07:00 today")
    check(StatsEngine.dayStart(data: noWake, at: day(5, 0)) == date(2027, 3, 9, 7, 0), "dayStart before 7 → yesterday 07:00")
    // wokeUp at 08:00 on the 10th, asked at 06:00 on the 11th = 22h ago → outside window.
    check(StatsEngine.dayStart(data: d, at: date(2027, 3, 11, 6, 0)) == date(2027, 3, 10, 7, 0), "stale wokeUp ignored")

    // Hunger: no meal since dayStart → counts from dayStart; long gap clamps to 0.
    var noMeal = d
    noMeal.events.removeAll { $0.kind == .meal }
    noMeal.assumedMealHours = [] // these checks are about logged meals only
    checkApprox(StatsEngine.compute(data: noMeal, now: day(11, 0)).hunger, 50, "hunger from dayStart (3h)")
    checkApprox(StatsEngine.compute(data: noMeal, now: day(16, 0)).hunger, 0, "hunger clamps to 0")
    noMeal.events.append(EventCheckIn(at: date(2027, 3, 10, 7, 30), kind: .meal)) // before dayStart (08:00)
    checkApprox(StatsEngine.compute(data: noMeal, now: day(11, 0)).hunger, 50, "meal before dayStart ignored")

    // Energy clamps at 0 on a brutal day.
    var brutal = d
    brutal.sessions.append(WorkSession(taskID: hardT.id, start: day(8, 0), end: day(23, 59)))
    check(StatsEngine.compute(data: brutal, now: day(23, 59)).energy == 0, "energy clamps at 0")
}

do { // Mood precedence.
    check(StatsEngine.mood(energy: 10, hunger: 10) == .exhausted, "exhausted beats hungry")
    check(StatsEngine.mood(energy: 30, hunger: 10) == .hungry, "hungry beats tired")
    check(StatsEngine.mood(energy: 30, hunger: 80) == .tired, "tired")
    check(StatsEngine.mood(energy: 40, hunger: 30) == .fine, "boundaries are strict (<)")
}

do { // Fitted model recovers synthetic coefficients.
    // True: rating = 6 − 0.25·awake − 0.5·hard − 1·easy + 0.5·breaks.
    // Full factorial over awake∈{8,12}, hard∈{0,2}, easy∈{0,1}, breaks∈{0,2}, twice
    // → 32 check-ins, all exact integers in 1...5.
    var d = AppData()
    let hardT = PetTask(title: "h", guessMinutes: 60, difficulty: .hard)
    let easyT = PetTask(title: "e", guessMinutes: 60, difficulty: .easy)
    d.tasks = [hardT, easyT]
    var dayIndex = 0
    for _ in 0..<2 { for awake in [8, 12] { for hard in [0, 2] { for easy in [0, 1] { for breaks in [0, 2] {
        let base = date(2027, 1, 1, 0).addingTimeInterval(Double(dayIndex) * 86_400)
        dayIndex += 1
        let at = { (h: Double) in base.addingTimeInterval(h * 3600) }
        d.events.append(EventCheckIn(at: at(7), kind: .wokeUp))
        if hard > 0 { d.sessions.append(WorkSession(taskID: hardT.id, start: at(8), end: at(8 + Double(hard)))) }
        if easy > 0 { d.sessions.append(WorkSession(taskID: easyT.id, start: at(11), end: at(11 + Double(easy)))) }
        for b in 0..<breaks { d.events.append(EventCheckIn(at: at(13 + Double(b) * 0.5), kind: .breakTaken)) }
        let rating = 6 - 0.25 * Double(awake) - 0.5 * Double(hard) - Double(easy) + 0.5 * Double(breaks)
        d.energyCheckIns.append(EnergyCheckIn(at: at(7 + Double(awake)), rating: Int(rating.rounded())))
    } } } } }
    check(d.energyCheckIns.count == 32, "32 synthetic check-ins")

    let model = StatsEngine.EnergyModel.fit(checkIns: d.energyCheckIns, data: d)!
    let want = [6, -0.25, -0.5, -1, 0.5, 0] // busy column all 0 → ridge keeps β5 at 0
    check(model.beta.count == 6, "fitted model has 6 coefficients")
    for (i, (got, w)) in zip(model.beta, want).enumerated() {
        checkApprox(got, w, "fitted β\(i)", tol: 0.05)
    }

    // A new day: awake 10h, nothing else → rating 3.5 → energy 62.5.
    let base = date(2027, 3, 1, 0)
    d.events.append(EventCheckIn(at: base.addingTimeInterval(7 * 3600), kind: .wokeUp))
    let s = StatsEngine.compute(data: d, now: base.addingTimeInterval(17 * 3600))
    check(s.reasons.contains("model: fitted on 32 check-ins"), "reason: fitted model")
    checkApprox(s.energy, 62.5, "fitted energy", tol: 1.5)

    // 19 check-ins → default model.
    var few = d
    few.energyCheckIns = Array(d.energyCheckIns.prefix(19))
    check(StatsEngine.compute(data: few, now: base.addingTimeInterval(17 * 3600)).reasons
            .contains("model: default (19/20 check-ins)"), "19 check-ins → default")
}

do { // busyHours: clipping to [dayStart, t], merging overlaps, all-day ignored, default drain.
    var d = AppData()
    let day = { (h: Int, m: Int) in date(2027, 3, 10, h, m) }
    let hardT = PetTask(title: "pset", guessMinutes: 60, difficulty: .hard)
    let easyT = PetTask(title: "email", guessMinutes: 60, difficulty: .easy)
    d.tasks = [hardT, easyT]
    d.events.append(EventCheckIn(at: day(8, 0), kind: .wokeUp))
    d.sessions.append(WorkSession(taskID: hardT.id, start: day(9, 0), end: day(12, 0)))
    d.sessions.append(WorkSession(taskID: easyT.id, start: day(13, 0), end: day(14, 0)))
    d.sessions.append(WorkSession(taskID: hardT.id, start: day(17, 0)))
    d.events.append(EventCheckIn(at: day(12, 30), kind: .breakTaken))
    d.events.append(EventCheckIn(at: day(15, 0), kind: .breakTaken))
    let t = day(18, 0)
    let evs = [
        FixedEvent(id: "a", title: "early", start: day(7, 0), end: day(8, 30)),     // 0.5h after wake
        FixedEvent(id: "b", title: "lec", start: day(9, 0), end: day(10, 0)),
        FixedEvent(id: "c", title: "rec", start: day(9, 30), end: day(11, 0)),      // overlaps b → 9–11 = 2h
        FixedEvent(id: "d", title: "inner", start: day(9, 45), end: day(10, 15)),   // fully inside, no extra
        FixedEvent(id: "e", title: "later", start: day(17, 30), end: day(19, 0)),   // 0.5h before t
        FixedEvent(id: "f", title: "tomorrow", start: day(19, 0), end: day(20, 0)), // after t
        FixedEvent(id: "g", title: "holiday", start: day(0, 0), end: date(2027, 3, 11, 0, 0), isAllDay: true),
    ]
    let f = StatsEngine.features(data: d, at: t, events: evs)
    checkApprox(f.busyHours, 3, "busyHours clipped + merged, all-day ignored")
    checkApprox(StatsEngine.busyHours(events: [evs[1], evs[2]], from: day(0, 0), to: t), 2, "overlapping events merged")
    checkApprox(StatsEngine.busyHours(events: [evs[6]], from: day(0, 0), to: t), 0, "all-day event ignored")
    checkApprox(StatsEngine.busyHours(events: [evs[1]], from: day(9, 20), to: day(9, 50)), 0.5, "event clipped both ends")
    checkApprox(StatsEngine.features(data: d, at: t).busyHours, 0, "no events → busy 0")

    let s = StatsEngine.compute(data: d, now: t, events: evs)
    // 55 (same day as above) − 2.5·3 = 47.5
    checkApprox(s.energy, 47.5, "default energy drains 2.5/busy hour")
    check(s.reasons.contains("3.0h in classes/meetings"), "reason: busy hours")
    check(!StatsEngine.compute(data: d, now: t).reasons.contains { $0.contains("classes") }, "no busy reason when 0")
}

do { // Fitted model recovers a busy coefficient from stored check-in busyHours.
    // True: rating = 6 − 0.25·awake − 0.5·hard − 0.5·busy over awake∈{8,12}, hard∈{0,2}, busy∈{0,2}, ×3.
    var d = AppData()
    let hardT = PetTask(title: "h", guessMinutes: 60, difficulty: .hard)
    d.tasks = [hardT]
    var dayIndex = 0
    for _ in 0..<3 { for awake in [8, 12] { for hard in [0, 2] { for busy in [0.0, 2.0] {
        let base = date(2027, 5, 1, 0).addingTimeInterval(Double(dayIndex) * 86_400)
        dayIndex += 1
        let at = { (h: Double) in base.addingTimeInterval(h * 3600) }
        d.events.append(EventCheckIn(at: at(7), kind: .wokeUp))
        if hard > 0 { d.sessions.append(WorkSession(taskID: hardT.id, start: at(8), end: at(8 + Double(hard)))) }
        let rating = 6 - 0.25 * Double(awake) - 0.5 * Double(hard) - 0.5 * busy
        d.energyCheckIns.append(EnergyCheckIn(at: at(7 + Double(awake)), rating: Int(rating.rounded()), busyHours: busy))
    } } } }
    // One old check-in without busyHours (nil → 0): awake 8, nothing else → rating 4.
    let old = date(2027, 4, 20, 0)
    d.events.append(EventCheckIn(at: old.addingTimeInterval(7 * 3600), kind: .wokeUp))
    d.energyCheckIns.append(EnergyCheckIn(at: old.addingTimeInterval(15 * 3600), rating: 4))
    let model = StatsEngine.EnergyModel.fit(checkIns: d.energyCheckIns, data: d)!
    checkApprox(model.beta[5], -0.5, "fitted busy coefficient β5", tol: 0.05)
    checkApprox(model.beta[2], -0.5, "fitted hard coefficient with busy present", tol: 0.05)
    checkApprox(model.beta[1], -0.25, "fitted awake coefficient with busy present", tol: 0.05)

    // Today: awake 10h, 2h of class from live events → rating 6 − 2.5 − 1 = 2.5 → energy 37.5.
    let base = date(2027, 6, 1, 0)
    d.events.append(EventCheckIn(at: base.addingTimeInterval(7 * 3600), kind: .wokeUp))
    let ev = FixedEvent(id: "x", title: "lec", start: base.addingTimeInterval(9 * 3600), end: base.addingTimeInterval(11 * 3600))
    let st = StatsEngine.compute(data: d, now: base.addingTimeInterval(17 * 3600), events: [ev])
    check(st.reasons.contains("model: fitted on 25 check-ins"), "fitted model with busy feature")
    checkApprox(st.energy, 37.5, "fitted energy uses live busy hours", tol: 1.5)
}

// MARK: - Scheduler

print("— Scheduler")

var ny = Calendar(identifier: .gregorian)
ny.timeZone = TimeZone(identifier: "America/New_York")!
/// Week of Mon 2027-02-01 (no DST change).
func nyd(_ d: Int, _ h: Int, _ mi: Int = 0, _ sec: Int = 0) -> Date {
    ny.date(from: DateComponents(year: 2027, month: 2, day: d, hour: h, minute: mi, second: sec))!
}
let mon = 1, tue = 2, fri = 5

/// A task whose prediction is exactly `minutes` (override).
func ptask(_ title: String, _ minutes: Double, _ diff: Difficulty = .hard, due: Date? = nil,
           created: Date = nyd(1, 0)) -> PetTask {
    PetTask(title: title, guessMinutes: minutes, overrideMinutes: minutes, difficulty: diff, due: due, createdAt: created)
}
func pdata(_ tasks: [PetTask], sessions: [WorkSession] = []) -> AppData {
    var d = AppData()
    d.calibrationStart = nyd(1, 0).addingTimeInterval(-30 * 86_400)
    d.tasks = tasks; d.sessions = sessions
    return d
}
func runPlan(_ d: AppData, _ events: [FixedEvent] = [], now: Date, _ tweak: (inout PlanSettings) -> Void = { _ in }) -> Plan {
    var s = PlanSettings(); tweak(&s)
    return Scheduler.plan(data: d, events: events, settings: s, now: now, calendar: ny)
}
func spans(_ p: Plan, _ id: UUID? = nil) -> [(Date, Date)] {
    p.blocks.filter { id == nil || $0.taskID == id }.map { ($0.start, $0.end) }
}
func same(_ got: [(Date, Date)], _ want: [(Date, Date)]) -> Bool {
    got.count == want.count && zip(got, want).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
}
func minutesOn(_ p: Plan, day: Int, _ id: UUID? = nil) -> Double {
    p.blocks.filter { (id == nil || $0.taskID == id) && ny.isDate($0.start, inSameDayAs: nyd(day, 12)) }
        .reduce(0) { $0 + $1.minutes }
}

do { // Day ending after midnight (dayEndHour 26 = 2am).
    let t = ptask("late", 120, due: nyd(fri, 12))
    let p1 = runPlan(pdata([t]), now: nyd(mon, 23)) { $0.dayEndHour = 26 }
    check(same(spans(p1), [(nyd(mon, 23), nyd(tue, 0, 30)), (nyd(tue, 0, 40), nyd(tue, 1, 10))]),
          "plans past midnight when the day ends at 2am")
    // Hard cap 1h: 23:00–00:00 uses Monday's cap; 00:10–02:00 is still Monday's plan day,
    // so the rest waits for Tuesday 9:00 (not "a new calendar day at midnight").
    let p2 = runPlan(pdata([t]), now: nyd(mon, 23)) { $0.dayEndHour = 26; $0.maxHardMinutesPerDay = 60 }
    check(same(spans(p2), [(nyd(mon, 23), nyd(tue, 0)), (nyd(tue, 9), nyd(tue, 10))]),
          "after-midnight work counts toward the evening's hard cap")
    // At 00:30 Monday's window (until 2am) is still open.
    let p3 = runPlan(pdata([ptask("now", 60, due: nyd(fri, 12))]), now: nyd(tue, 0, 30)) { $0.dayEndHour = 26 }
    check(same(spans(p3), [(nyd(tue, 0, 30), nyd(tue, 1, 30))]), "yesterday's late window still usable after midnight")
}

do { // Avoids events + gaps on both sides; respects the day window start.
    let t = ptask("lab", 120, due: nyd(fri, 23, 59))
    let ev = FixedEvent(id: "c", title: "class", start: nyd(mon, 10), end: nyd(mon, 11))
    let p = runPlan(pdata([t]), [ev], now: nyd(mon, 8))
    // 9:00 window start; event padded to 9:50–11:10.
    check(same(spans(p), [(nyd(mon, 9), nyd(mon, 9, 50)), (nyd(mon, 11, 10), nyd(mon, 12, 20))]),
          "blocks avoid event + 10 min gap before/after, start at 9:00")
    check(p.warnings.isEmpty, "feasible → no warnings")
    check(p.createdAt == nyd(mon, 8), "plan createdAt = now")
    let p2 = runPlan(pdata([t]), [ev], now: nyd(mon, 8))
    check(p == p2, "deterministic (incl. block IDs)")
    check(Set(p.blocks.map(\.id)).count == p.blocks.count, "block IDs unique")

    // All-day events are ignored.
    let allDay = FixedEvent(id: "h", title: "holiday", start: nyd(mon, 0), end: nyd(tue, 0), isAllDay: true)
    check(same(spans(runPlan(pdata([t]), [allDay], now: nyd(mon, 8))),
               [(nyd(mon, 9), nyd(mon, 10, 30)), (nyd(mon, 10, 40), nyd(mon, 11, 10))]), "all-day event ignored")
}

do { // Starts at `now` rounded up to 5 minutes.
    let t = ptask("read", 30, .easy)
    check(same(spans(runPlan(pdata([t]), now: nyd(mon, 13, 2, 30))), [(nyd(mon, 13, 5), nyd(mon, 13, 35))]),
          "now 13:02:30 → starts 13:05")
    check(same(spans(runPlan(pdata([t]), now: nyd(mon, 13, 5))), [(nyd(mon, 13, 5), nyd(mon, 13, 35))]),
          "now on a 5-min boundary stays")
}

do { // Day window end: late evening spills to the next morning.
    let t = ptask("essay", 60, .easy)
    let p = runPlan(pdata([t]), now: nyd(mon, 22, 30))
    check(same(spans(p), [(nyd(mon, 22, 30), nyd(mon, 23)), (nyd(tue, 9), nyd(tue, 9, 30))]),
          "respects dayEndHour, continues at next dayStartHour")
    let narrow = runPlan(pdata([t]), now: nyd(mon, 8)) { $0.dayStartHour = 14; $0.dayEndHour = 15 }
    check(same(spans(narrow), [(nyd(mon, 14), nyd(mon, 15))]), "custom day window")
}

do { // EDF order: due first (earliest), ties hard before easy, then no-due by createdAt.
    let a = ptask("A wed", 60, due: nyd(3, 23), created: nyd(1, 3))
    let d = ptask("D tue easy", 60, .easy, due: nyd(tue, 23), created: nyd(1, 1))
    let b = ptask("B tue hard", 60, due: nyd(tue, 23), created: nyd(1, 2))
    let c = ptask("C no due", 60, created: nyd(1, 0, 30))
    let c2 = ptask("C2 no due", 60, created: nyd(1, 0, 10))
    let p = runPlan(pdata([a, c, d, c2, b]), now: nyd(mon, 9))
    check(p.blocks.map(\.taskID) == [b.id, d.id, a.id, c2.id, c.id], "EDF order, hard-first tie-break, no-due last by age")
    check(p.blocks.first?.start == nyd(mon, 9) && p.blocks[1].start == nyd(mon, 10, 10), "consecutive tasks separated by gap")
    check(zip(p.blocks, p.blocks.dropFirst()).allSatisfy { $0.start < $1.start }, "blocks sorted by start")
}

do { // Chunking at maxBlock; final remainder may be shorter than minBlock.
    let t = ptask("big", 200, .easy)
    check(same(spans(runPlan(pdata([t]), now: nyd(mon, 9))),
               [(nyd(mon, 9), nyd(mon, 10, 30)), (nyd(mon, 10, 40), nyd(mon, 12, 10)), (nyd(mon, 12, 20), nyd(mon, 12, 40))]),
          "chunks of 90 + gaps, 20 min final remainder")

    // A 20-min hole won't take a non-final chunk (min block 25) ...
    let ev = FixedEvent(id: "c", title: "class", start: nyd(mon, 9, 30), end: nyd(mon, 12))
    let long = ptask("long", 60, .easy)
    check(same(spans(runPlan(pdata([long]), [ev], now: nyd(mon, 9))), [(nyd(mon, 12, 10), nyd(mon, 13, 10))]),
          "no chunk shorter than minBlock in a 20-min hole")
    // ... but a 15-min task (its whole remainder) fits there.
    let short = ptask("short", 15, .easy)
    check(same(spans(runPlan(pdata([short]), [ev], now: nyd(mon, 9))), [(nyd(mon, 9), nyd(mon, 9, 15))]),
          "final remainder under minBlock allowed")
    // 95 min with maxBlock 90 → crumb of 5 still gets placed; 92 → 2-min crumb dropped.
    check(spans(runPlan(pdata([ptask("x", 95, .easy)]), now: nyd(mon, 9))).count == 2, "5-min final remainder placed")
    let crumb = runPlan(pdata([ptask("x", 92, .easy, due: nyd(fri, 12))]), now: nyd(mon, 9))
    check(crumb.blocks.count == 1 && crumb.warnings.isEmpty, "<5-min crumb dropped, no warning")
}

do { // Hard cap counts tracked hard time today; easy work is uncapped.
    let done = PetTask(title: "earlier", guessMinutes: 60, difficulty: .hard, createdAt: nyd(1, 0), completedAt: nyd(mon, 13))
    let tracked = WorkSession(taskID: done.id, start: nyd(mon, 9), end: nyd(mon, 13))               // 4h hard today
    let yesterday = WorkSession(taskID: done.id, start: nyd(1, 0).addingTimeInterval(-3600), end: nyd(mon, 0, 30)) // 30m today
    let t = ptask("pset", 180, due: nyd(fri, 23))
    let p = runPlan(pdata([done, t], sessions: [tracked, yesterday]), now: nyd(mon, 13))
    // 300 − 240 − 30 = 30 left today (exactly minBlock... 30 ≥ 25 so placed).
    checkApprox(minutesOn(p, day: mon), 30, "today's hard plan = cap − tracked (incl. session crossing midnight)")
    check(same(spans(p), [(nyd(mon, 13), nyd(mon, 13, 30)), (nyd(tue, 9), nyd(tue, 10, 30)), (nyd(tue, 10, 40), nyd(tue, 11, 40))]),
          "rest of hard task moves to tomorrow")

    // Cap leaves 20 min (< minBlock) → nothing today.
    let more = WorkSession(taskID: done.id, start: nyd(mon, 7), end: nyd(mon, 7, 10))
    let p2 = runPlan(pdata([done, t], sessions: [tracked, yesterday, more]), now: nyd(mon, 13))
    checkApprox(minutesOn(p2, day: mon), 0, "cap remainder below minBlock → no block today")

    // Easy work ignores the cap entirely.
    let e = ptask("reading", 600, .easy, due: nyd(fri, 23))
    let pe = runPlan(pdata([done, e], sessions: [tracked]), now: nyd(mon, 13))
    checkApprox(minutesOn(pe, day: mon), 540, "easy work uncapped (fills the day)")

    // Several hard tasks share the cap; no day over it.
    let h1 = ptask("h1", 240, due: nyd(fri, 23), created: nyd(1, 1))
    let h2 = ptask("h2", 240, due: nyd(fri, 23), created: nyd(1, 2))
    let ph = runPlan(pdata([h1, h2]), now: nyd(mon, 9))
    check((1...7).allSatisfy { minutesOn(ph, day: $0) <= 300 }, "hard cap shared across tasks")
    checkApprox(minutesOn(ph, day: mon), 300, "hard cap reached on day 1")
}

do { // Infeasible: partial placement, warning, nothing after due.
    let due = nyd(tue, 23, 59)
    let t = ptask("15-122 lab", 900, due: due)
    let p = runPlan(pdata([t]), now: nyd(mon, 9))
    checkApprox(p.blocks.reduce(0) { $0 + $1.minutes }, 600, "places what fits (2 days × 5h cap)")
    check(p.blocks.allSatisfy { $0.end <= due }, "nothing placed after the deadline")
    check(p.warnings.count == 1 && p.warnings[0].taskID == t.id, "one warning for infeasible task")
    check(p.warnings.first?.message == "Can't fit all of 15-122 lab before Tue 11:59 PM within your 5h/day hard-work cap (5h short). Move the deadline, raise the cap, or trim the task?",
          "friendly cap warning text (got \(p.warnings.first?.message ?? "nil"))")

    // Calendar-limited (easy): due in an hour.
    let e = ptask("form", 120, .easy, due: nyd(mon, 10))
    let pe = runPlan(pdata([e]), now: nyd(mon, 9))
    check(same(spans(pe), [(nyd(mon, 9), nyd(mon, 10))]), "easy partial block ends exactly at due")
    check(pe.warnings.first?.message == "Can't fit all of form before Mon 10:00 AM around your calendar (1h short). Move the deadline or trim the task?",
          "calendar warning text (got \(pe.warnings.first?.message ?? "nil"))")

    // No-due tasks that don't fit: plan what fits within the horizon, no warning.
    let huge = ptask("someday", 5000)
    let ph = runPlan(pdata([huge]), now: nyd(mon, 9))
    check(ph.warnings.isEmpty, "no warning for no-due overflow")
    check(ph.blocks.allSatisfy { $0.end <= nyd(8, 0) } && minutesOn(ph, day: 7) > 0, "horizon = 7 days incl. today")
}

do { // Overdue: ASAP + gentle warning.
    let t = ptask("reflection", 60, .easy, due: nyd(1, 0).addingTimeInterval(-7 * 3600)) // Sun 5 PM
    let p = runPlan(pdata([t]), now: nyd(mon, 9))
    check(same(spans(p), [(nyd(mon, 9), nyd(mon, 10))]), "overdue task planned ASAP")
    check(p.warnings.count == 1 && p.warnings[0].message.hasPrefix("reflection was due Sun 5:00 PM."),
          "overdue warning (got \(p.warnings.first?.message ?? "nil"))")
    // Overdue sorts before anything due later.
    let later = ptask("later", 60, .easy, due: nyd(tue, 12), created: nyd(1, 0).addingTimeInterval(-86_400 * 3))
    check(runPlan(pdata([later, t]), now: nyd(mon, 9)).blocks.first?.taskID == t.id, "overdue first")
}

do { // Remaining = prediction − tracked; running session counts up to now; < 5 min skipped.
    let t = ptask("pset", 120)
    let running = WorkSession(taskID: t.id, start: nyd(mon, 9, 30))
    check(same(spans(runPlan(pdata([t], sessions: [running]), now: nyd(mon, 10))), [(nyd(mon, 10), nyd(mon, 11, 30))]),
          "running session reduces remaining (120 − 30)")
    let almost = WorkSession(taskID: t.id, start: nyd(mon, 7), end: nyd(mon, 8, 57)) // 117 min
    check(runPlan(pdata([t], sessions: [almost]), now: nyd(mon, 10)).blocks.isEmpty, "remaining 3 min → skipped")
    var doneT = ptask("done", 60); doneT.completedAt = nyd(mon, 8)
    check(runPlan(pdata([doneT]), now: nyd(mon, 10)).blocks.isEmpty, "completed tasks not planned")
    // No override: uses Estimator (no history after calibration → 1.5× guess).
    let g = PetTask(title: "g", guessMinutes: 40, difficulty: .easy, createdAt: nyd(1, 0))
    checkApprox(runPlan(pdata([g]), now: nyd(mon, 9)).blocks.reduce(0) { $0 + $1.minutes }, 60, "uses Estimator prediction")
}

do { // Known greedy weakness (see Scheduler doc comment): fails where another order fits.
    let e = ptask("E", 120, .easy, due: nyd(tue, 14))
    let h = ptask("H", 240, .hard, due: nyd(tue, 23))
    let evs = [FixedEvent(id: "m", title: "busy", start: nyd(mon, 12), end: nyd(mon, 23)),
               FixedEvent(id: "t", title: "busy", start: nyd(tue, 14), end: nyd(tue, 23))]
    let p = runPlan(pdata([e, h]), evs, now: nyd(mon, 9)) {
        $0.gapMinutes = 0; $0.maxHardMinutesPerDay = 120; $0.minBlockMinutes = 5; $0.maxBlockMinutes = 240
    }
    check(same(spans(p, e.id), [(nyd(mon, 9), nyd(mon, 11))]), "greedy puts E in its earliest slot")
    check(p.warnings.count == 1 && p.warnings[0].taskID == h.id && p.warnings[0].message.contains("(1h short)"),
          "greedy then can't fit H (1h short) though a feasible schedule exists")
}


// MARK: - Auto check-ins (idle inference + assumed meals)

print("— Auto check-ins")

do {
    let cal = Calendar.current
    func at(_ h: Int, _ m: Int = 0, day d: Int = 10) -> Date { date(2027, 3, d, h, m) }

    // Overnight gap ending in the morning → woke up.
    check(ActivityInference.classify(gapStart: at(0, 30), gapEnd: at(8, 15), events: [], calendar: cal) == .wokeUp,
          "overnight gap → wokeUp")
    // Long gap ending in the evening isn't waking up → just a break.
    check(ActivityInference.classify(gapStart: at(14), gapEnd: at(19), events: [], calendar: cal) == .breakTaken,
          "long afternoon gap → break")
    // Short daytime gap → break; too short → nothing.
    check(ActivityInference.classify(gapStart: at(15), gapEnd: at(15, 20), events: [], calendar: cal) == .breakTaken,
          "20 min idle → break")
    check(ActivityInference.classify(gapStart: at(15), gapEnd: at(15, 5), events: [], calendar: cal) == nil,
          "5 min idle → nothing")
    // Away during a lecture → not a break.
    let lecture = FixedEvent(id: "l", title: "Lecture", start: at(10), end: at(11, 20))
    check(ActivityInference.classify(gapStart: at(10), gapEnd: at(11, 20), events: [lecture], calendar: cal) == nil,
          "idle during class → not a break")

    // Assumed meals: with no logged meal, hunger resets at 12:30.
    var d = AppData()
    d.events = [EventCheckIn(at: at(8), kind: .wokeUp, auto: true)]
    let s = StatsEngine.compute(data: d, now: at(14, 30))
    checkApprox(s.hunger, 100 - 100 * 2.0 / 6, "hunger counts from assumed 12:30 lunch")
    check(s.reasons.contains { $0.contains("auto-detected") }, "auto check-ins mentioned in reasons")
    // A later logged meal wins over the assumed one.
    d.events.append(EventCheckIn(at: at(13, 30), kind: .meal))
    checkApprox(StatsEngine.compute(data: d, now: at(14, 30)).hunger, 100 - 100 * 1.0 / 6, "logged meal after assumed wins")
    // Custom meal times.
    var c = AppData()
    c.events = [EventCheckIn(at: at(8), kind: .wokeUp)]
    c.assumedMealHours = [14]
    checkApprox(StatsEngine.compute(data: c, now: at(14, 30)).hunger, 100 - 100 * 0.5 / 6, "custom meal hour")
}

// MARK: - Store: edit task, undo check-in

print("— Store edits")

MainActor.assumeIsolated {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("petcorechecks-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let store = Store(fileURL: url)

    // Edit: changes the task's fields, keeps sessions + override (training data stays honest).
    let t = store.addTask(title: "pset 3", guessMinutes: 60, tags: ["pset"])
    store.setOverride(taskID: t.id, minutes: 30)
    store.start(taskID: t.id, at: now.addingTimeInterval(-1_800))
    store.stopActive(at: now)
    let due = now.addingTimeInterval(86_400)
    store.updateTask(taskID: t.id, title: "pset 3 (long)", guessMinutes: 120, tags: ["pset", "15-122"],
                     difficulty: .easy, due: due, isRecurring: true)
    let e = store.task(t.id)!
    check(e.title == "pset 3 (long)" && e.guessMinutes == 120 && e.tags == ["pset", "15-122"]
          && e.difficulty == .easy && e.due == due && e.isRecurring, "updateTask changes fields")
    check(e.overrideMinutes == 30 && e.createdAt == t.createdAt && e.completedAt == nil,
          "updateTask keeps override/createdAt/completedAt")
    checkApprox(store.actualMinutes(taskID: t.id, now: now), 30, "updateTask keeps sessions")
    store.updateTask(taskID: t.id, title: "x", guessMinutes: 10, tags: [], difficulty: .hard,
                     due: nil, isRecurring: false)
    check(store.task(t.id)!.due == nil, "updateTask can clear due")
    check(Store(fileURL: url).task(t.id)?.title == "x", "updateTask is saved")

    // Undo: removes exactly that check-in, energy or event, and saves.
    let r1 = store.logEnergy(rating: 2, at: now)
    let r2 = store.logEnergy(rating: 4, at: now)
    let m = store.log(.meal, at: now)
    let b = store.log(.breakTaken, at: now)
    check(store.removeCheckIn(id: r2), "removeCheckIn energy → true")
    check(store.data.energyCheckIns.map(\.id) == [r1], "only that energy check-in removed")
    check(store.removeCheckIn(id: m), "removeCheckIn event → true")
    check(store.data.events.map(\.id) == [b], "only that event removed")
    check(!store.removeCheckIn(id: m), "removing again → false")
    check(!store.removeCheckIn(id: UUID()), "unknown id → false")
    let reloaded = Store(fileURL: url)
    check(reloaded.data.energyCheckIns.map(\.id) == [r1] && reloaded.data.events.map(\.id) == [b],
          "removeCheckIn is saved")

    // Renaming a recurring task carries its default to the new title.
    let rt = store.addTask(title: "Weekly reading", guessMinutes: 60, isRecurring: true)
    store.setRecurringDefault(taskID: rt.id, minutes: 45)
    store.updateTask(taskID: rt.id, title: "Reading log", guessMinutes: 60, tags: [],
                     difficulty: .hard, due: nil, isRecurring: true)
    checkApprox(store.recurringDefault(for: store.task(rt.id)!) ?? -1, 45, "rename keeps default")
    check(store.data.recurringDefaults?["weekly reading"] == 45, "old title's default kept")
}

print("— Notion import")

do {
    check(NotionImport.databaseID(from: "https://app.notion.com/p/43f8140d0c0880b18f50f5a7e26e063e?v=43f8140d0c08801fb8b1000cfb98cfea&source=copy_link")
          == "43f8140d0c0880b18f50f5a7e26e063e", "database ID from link (ignores ?v=)")
    check(NotionImport.databaseID(from: "https://www.notion.so/me/Tasks-Tracker-43f8140d0c0880b18f50f5a7e26e063e")
          == "43f8140d0c0880b18f50f5a7e26e063e", "database ID from titled link")
    check(NotionImport.databaseID(from: "43f8140d-0c08-80b1-8f50-f5a7e26e063e")
          == "43f8140d0c0880b18f50f5a7e26e063e", "database ID from dashed UUID")
    check(NotionImport.databaseID(from: "not a link") == nil, "bad link → nil")

    let json = """
    {"results": [
      {"id": "p1", "archived": false, "properties": {
        "Task name": {"title": [{"plain_text": "HW3 "}, {"plain_text": "real analysis"}]},
        "Status": {"status": {"name": "Not started"}},
        "Due date": {"date": {"start": "2027-01-20"}},
        "Approx Hours Left": {"number": 2.5},
        "Effort level": {"select": {"name": "Large"}},
        "Task type": {"multi_select": [{"name": "pset"}, {"name": "21-355"}]}}},
      {"id": "p2", "properties": {
        "Task name": {"title": [{"plain_text": "Read ch. 2"}]},
        "Status": {"status": {"name": "Done"}},
        "Due date": {"date": {"start": "2027-01-21T15:00:00.000Z"}},
        "Approx Hours Left": {"number": null},
        "Effort level": {"select": {"name": "Small"}},
        "Task type": {"multi_select": []}}},
      {"id": "p3", "in_trash": true, "properties": {"Task name": {"title": []}}}
    ], "has_more": true, "next_cursor": "c2"}
    """
    let (rows, next) = try! NotionImport.parseQuery(Data(json.utf8))
    check(rows.count == 3 && next == "c2", "parses rows + cursor")
    let r1 = rows[0], r2 = rows[1]
    check(r1.title == "HW3 real analysis" && !r1.isDone && r1.tags == ["pset", "21-355"], "row fields")
    let dc = Calendar.current.dateComponents([.year, .month, .day, .hour], from: r1.due!)
    check(dc.year == 2027 && dc.month == 1 && dc.day == 20 && dc.hour == 23, "date-only due → end of day")
    check(r2.due == ISO8601DateFormatter().date(from: "2027-01-21T15:00:00Z"), "datetime due")
    checkApprox(r1.guessMinutes, 150, "guess from hours left")
    checkApprox(r2.guessMinutes, 30, "guess falls back to effort")
    checkApprox(NotionTask(pageID: "x", title: "x").guessMinutes, 60, "no hours/effort → 1h")
    check(r2.isDone && rows[2].isRemoved, "done + trashed flags")

    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var d = AppData()
    var s = NotionImport.merge(rows, into: &d, now: t0)
    check(s.added == 1 && d.tasks.count == 1, "imports only open, named, live rows")
    var task = d.tasks[0]
    check(task.notionPageID == "p1" && task.overrideMinutes == nil, "linked, no override")

    s = NotionImport.merge(rows, into: &d, now: t0)
    check(s == NotionImport.Summary(), "re-sync with no changes is a no-op")

    // 40 min tracked, then hours left lowered to 1 in Notion → override 40 + 60, guess unchanged.
    d.sessions.append(WorkSession(taskID: task.id, start: t0, end: t0.addingTimeInterval(40 * 60)))
    var edited = r1; edited.hoursLeft = 1; edited.title = "HW3"
    NotionImport.merge([edited], into: &d, now: t0)
    task = d.tasks[0]
    checkApprox(task.overrideMinutes ?? -1, 100, "hours-left change → override = tracked + left")
    checkApprox(task.guessMinutes, 150, "guess never rewritten")
    check(task.title == "HW3", "title follows Notion")

    edited.isDone = true
    NotionImport.merge([edited], into: &d, now: t0)
    check(d.tasks[0].completedAt == t0, "Done in Notion completes")
    edited.isDone = false
    NotionImport.merge([edited], into: &d, now: t0)
    check(d.tasks[0].completedAt == nil, "moving out of Done reopens")

    // Removed from Notion: kept (unlinked) because it has sessions; a fresh one is deleted.
    var fresh = r1; fresh.pageID = "p9"
    NotionImport.merge([edited, fresh], into: &d, now: t0)
    check(d.tasks.count == 2, "second task imported")
    s = NotionImport.merge([], into: &d, now: t0)
    check(s.removed == 2 && d.tasks.count == 1 && d.tasks[0].notionPageID == nil,
          "removed: worked-on task kept + unlinked, untouched one deleted")

    // Someone else's database: different column names, found by type (+ name hints).
    let other = """
    {"results": [{"id": "q1", "properties": {
        "Name": {"type": "title", "title": [{"plain_text": "Lab report"}]},
        "Finished": {"type": "checkbox", "checkbox": true},
        "Created": {"type": "date", "date": {"start": "2027-01-01"}},
        "Deadline": {"type": "date", "date": {"start": "2027-02-03"}},
        "Priority score": {"type": "number", "number": 9},
        "Estimate (min)": {"type": "number", "number": 90},
        "Class": {"type": "multi_select", "multi_select": [{"name": "15-122"}]}}},
      {"id": "q2", "properties": {
        "Name": {"type": "title", "title": [{"plain_text": "Essay"}]},
        "State": {"type": "status", "status": {"name": "Completed"}},
        "Points": {"type": "number", "number": 3}}}
    ], "has_more": false}
    """
    let (o, _) = try! NotionImport.parseQuery(Data(other.utf8))
    check(o[0].title == "Lab report" && o[0].isDone, "other DB: title + checkbox done")
    check(Calendar.current.component(.month, from: o[0].due!) == 2, "other DB: due prefers 'Deadline' over 'Created'")
    checkApprox(o[0].hoursLeft ?? -1, 1.5, "other DB: estimate in minutes → hours (not 'Priority score')")
    check(o[0].tags == ["15-122"], "other DB: tags from 'Class'")
    check(o[1].isDone && o[1].hoursLeft == nil, "other DB: 'Completed' status done; unrelated number ignored")

    let search = """
    {"results": [{"object": "database", "id": "43f8140d-0c08-80b1-8f50-f5a7e26e063e",
                  "title": [{"plain_text": "Tasks Tracker"}]},
                 {"object": "page", "id": "x"},
                 {"object": "database", "id": "abc", "title": []}]}
    """
    let dbs = try! NotionImport.parseSearch(Data(search.utf8))
    check(dbs == [.init(id: "43f8140d0c0880b18f50f5a7e26e063e", title: "Tasks Tracker"),
                  .init(id: "abc", title: "Untitled")], "search → databases only, dashless IDs")

    // Old data files (no notion fields) still decode.
    let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"x","tags":[],"guessMinutes":5,"difficulty":"hard","isRecurring":false,"createdAt":0}"#
    check((try? JSONDecoder().decode(PetTask.self, from: Data(old.utf8)))?.notionPageID == nil,
          "old task JSON decodes")
}

print("\(passed) passed, \(failures.count) failed")
if !failures.isEmpty { exit(1) }
