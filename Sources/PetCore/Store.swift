import Foundation
import Observation

/// Owns AppData, persists it, exposes actions. The UI observes this.
@Observable
@MainActor
public final class Store {
    public private(set) var data: AppData
    private let fileURL: URL

    nonisolated public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PetScheduler", isDirectory: true)
            .appendingPathComponent("data.json")
    }

    public init(fileURL: URL = Store.defaultURL) {
        self.fileURL = fileURL
        if let raw = try? Data(contentsOf: fileURL),
           let decoded = try? Store.decoder.decode(AppData.self, from: raw) {
            data = decoded
        } else {
            data = AppData()
        }
        replan()
    }

    // MARK: Queries

    public var openTasks: [PetTask] {
        data.tasks.filter { $0.completedAt == nil }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    public var activeSession: WorkSession? {
        data.sessions.first { $0.end == nil }
    }

    public func task(_ id: UUID) -> PetTask? {
        data.tasks.first { $0.id == id }
    }

    public func actualMinutes(taskID: UUID, now: Date = Date()) -> Double {
        data.sessions.filter { $0.taskID == taskID }.reduce(0) { $0 + $1.minutes(now: now) }
    }

    public func prediction(for task: PetTask, now: Date = Date()) -> Prediction {
        Estimator.predict(task: task, data: data, now: now)
    }

    public func stats(now: Date = Date()) -> PetStats {
        StatsEngine.compute(data: data, now: now, events: fixedEvents)
    }

    // MARK: Calendar + plan (derived, not persisted)

    /// Fixed events from the calendar, set by the app's calendar service. Not saved:
    /// the calendar owns them.
    public private(set) var fixedEvents: [FixedEvent] = []
    /// The current plan. Recomputed by `replan`, never saved (derived data).
    public private(set) var plan: Plan?

    public var planSettings: PlanSettings { data.planSettings ?? PlanSettings() }

    public func setFixedEvents(_ events: [FixedEvent], now: Date = Date()) {
        fixedEvents = events
        replan(now: now)
    }

    public func updatePlanSettings(_ s: PlanSettings, now: Date = Date()) {
        data.planSettings = s
        save()
        replan(now: now)
    }

    public func replan(now: Date = Date()) {
        plan = Scheduler.plan(data: data, events: fixedEvents, settings: planSettings, now: now)
    }

    // MARK: Actions

    @discardableResult
    public func addTask(title: String, guessMinutes: Double, tags: [String] = [],
                        difficulty: Difficulty = .hard, due: Date? = nil,
                        isRecurring: Bool = false) -> PetTask {
        let t = PetTask(title: title, tags: tags, guessMinutes: guessMinutes,
                        difficulty: difficulty, due: due, isRecurring: isRecurring)
        data.tasks.append(t)
        save()
        return t
    }

    /// Starts a session for the task. Stops any other running session first.
    public func start(taskID: UUID, at now: Date = Date()) {
        stopActive(at: now, save: false)
        data.sessions.append(WorkSession(taskID: taskID, start: now))
        save()
    }

    public func stopActive(at now: Date = Date()) {
        stopActive(at: now, save: true)
    }

    private func stopActive(at now: Date, save shouldSave: Bool) {
        if let i = data.sessions.firstIndex(where: { $0.end == nil }) {
            data.sessions[i].end = now
            if shouldSave { save() }
        }
    }

    public func complete(taskID: UUID, at now: Date = Date()) {
        if activeSession?.taskID == taskID { stopActive(at: now, save: false) }
        if let i = data.tasks.firstIndex(where: { $0.id == taskID }) {
            data.tasks[i].completedAt = now
        }
        save()
    }

    public func setOverride(taskID: UUID, minutes: Double?) {
        if let i = data.tasks.firstIndex(where: { $0.id == taskID }) {
            data.tasks[i].overrideMinutes = minutes
            save()
        }
    }

    public func deleteTask(taskID: UUID) {
        data.tasks.removeAll { $0.id == taskID }
        data.sessions.removeAll { $0.taskID == taskID }
        save()
    }

    public func logEnergy(rating: Int, at now: Date = Date()) {
        let busy = StatsEngine.features(data: data, at: now, events: fixedEvents).busyHours
        data.energyCheckIns.append(EnergyCheckIn(at: now, rating: rating, busyHours: busy))
        save()
    }

    public func log(_ kind: CheckInKind, at now: Date = Date(), auto: Bool = false) {
        data.events.append(EventCheckIn(at: now, kind: kind, auto: auto ? true : nil))
        save()
    }

    /// Called by the app's idle monitor when I come back to the Mac after being away.
    /// Turns the gap into an automatic wake-up or break (or nothing). Returns what was logged.
    @discardableResult
    public func recordIdleGap(start: Date, end: Date) -> CheckInKind? {
        guard let kind = ActivityInference.classify(gapStart: start, gapEnd: end, events: fixedEvents)
        else { return nil }
        log(kind, at: end, auto: true)
        return kind
    }

    public func endCalibration(at now: Date = Date()) {
        data.calibrationEndedAt = now
        save()
    }

    // MARK: Persistence

    public func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let raw = try Store.encoder.encode(data)
            try raw.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("PetScheduler: save failed: \(error)")
        }
        // Proactive: every change (new task, finished task, override…) refreshes the plan.
        replan()
    }

    nonisolated static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    nonisolated static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
