import Foundation

// MARK: - Raw data (sacred: stored as-is, never derived)

public enum Difficulty: String, Codable, CaseIterable, Sendable {
    case easy, hard
}

public struct PetTask: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    /// Broad tags like "pset", "reading", "lab", plus optional course tag like "15-122".
    public var tags: [String]
    /// My guess, in minutes.
    public var guessMinutes: Double
    /// Manual override of the predicted time. Changes the prediction only, never training data.
    public var overrideMinutes: Double?
    public var difficulty: Difficulty
    public var due: Date?
    public var isRecurring: Bool
    public var createdAt: Date
    public var completedAt: Date?
    /// Notion page this task was imported from (§8b). nil = an app-only task.
    public var notionPageID: String?
    /// "Approx Hours Left" as last seen in Notion, to notice when I change it there.
    public var notionHoursLeft: Double?

    public init(id: UUID = UUID(), title: String, tags: [String] = [], guessMinutes: Double,
                overrideMinutes: Double? = nil, difficulty: Difficulty = .hard, due: Date? = nil,
                isRecurring: Bool = false, createdAt: Date = Date(), completedAt: Date? = nil) {
        self.id = id; self.title = title; self.tags = tags; self.guessMinutes = guessMinutes
        self.overrideMinutes = overrideMinutes; self.difficulty = difficulty; self.due = due
        self.isRecurring = isRecurring; self.createdAt = createdAt; self.completedAt = completedAt
    }
}

/// One start/stop interval of working on a task. Actual time = sum of a task's sessions.
public struct WorkSession: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var taskID: UUID
    public var start: Date
    public var end: Date?   // nil = currently running

    public init(id: UUID = UUID(), taskID: UUID, start: Date, end: Date? = nil) {
        self.id = id; self.taskID = taskID; self.start = start; self.end = end
    }

    public func minutes(now: Date = Date()) -> Double {
        (end ?? now).timeIntervalSince(start) / 60
    }
}

/// "How's your energy?" one-tap rating, 1 (dead) ... 5 (great).
public struct EnergyCheckIn: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var at: Date
    public var rating: Int
    /// Hours of calendar events (classes, meetings) attended so far that day, captured at
    /// check-in time. Raw data for fitting the class-time energy drain. nil in old data.
    public var busyHours: Double?

    public init(id: UUID = UUID(), at: Date = Date(), rating: Int, busyHours: Double? = nil) {
        self.id = id; self.at = at; self.rating = min(5, max(1, rating)); self.busyHours = busyHours
    }
}

public enum CheckInKind: String, Codable, Sendable {
    case meal, breakTaken, wokeUp, wentToSleep
}

public struct EventCheckIn: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var at: Date
    public var kind: CheckInKind
    /// true = inferred by the app (e.g. from Mac idle time), not tapped by me. nil in old data.
    public var auto: Bool?

    public init(id: UUID = UUID(), at: Date = Date(), kind: CheckInKind, auto: Bool? = nil) {
        self.id = id; self.at = at; self.kind = kind; self.auto = auto
    }
}

/// Everything persisted, in one file.
public struct AppData: Codable, Sendable {
    public var tasks: [PetTask] = []
    public var sessions: [WorkSession] = []
    public var energyCheckIns: [EnergyCheckIn] = []
    public var events: [EventCheckIn] = []
    /// When calibration mode (0.75x blocks) began.
    public var calibrationStart: Date = Date()
    /// Manual switch from calibration to learned mode (nil = still auto/calibrating).
    public var calibrationEndedAt: Date?
    /// Planner settings. Optional so data files written before this field existed still decode
    /// (a non-optional new field would make decoding fail and silently reset everything).
    public var planSettings: PlanSettings?
    /// Hours of the day I usually eat (12.5 = 12:30). Hunger resets at these times unless I log
    /// a meal myself. nil = use the defaults. Optional for old data files.
    public var assumedMealHours: [Double]?
    /// "Change default" overrides: minutes for a recurring task, keyed by normalized title.
    /// Applies to every open and future instance with that title. Changes the prediction only,
    /// never training data. Optional for old data files.
    public var recurringDefaults: [String: Double]?

    public static let defaultMealHours: [Double] = [12.5, 18.5]

    public init() {}
}

// MARK: - Derived (always recomputable from AppData)

public enum PetMood: String, Codable, Sendable {
    case fine, tired, hungry, exhausted
}

public struct PetStats: Sendable, Equatable {
    /// 0...100. Defined as predicted check-in rating mapped onto 0...100.
    public var energy: Double
    /// 0...100, 100 = full.
    public var hunger: Double
    public var mood: PetMood
    /// Human-readable reasons, for the "why is my pet tired" debug view.
    public var reasons: [String]

    public init(energy: Double, hunger: Double, mood: PetMood, reasons: [String] = []) {
        self.energy = energy; self.hunger = hunger; self.mood = mood; self.reasons = reasons
    }
}

public enum PredictionSource: String, Sendable {
    case calibration   // 0.75x guess during calibration phase
    case multiplier    // blended per-tag multiplier
    case regression    // global log-regression + tag offset
    case recurring     // average of last 3 actuals of same recurring task
    case override      // user's manual override, just this once (this task only)
    case recurringDefault // user's "change default" for a recurring title
}

public struct Prediction: Sendable, Equatable {
    /// What gets scheduled.
    public var minutes: Double
    public var source: PredictionSource
    /// What the app itself would predict, ignoring any override (to show "You set X · App predicts Y").
    public var appMinutes: Double

    public init(minutes: Double, source: PredictionSource, appMinutes: Double) {
        self.minutes = minutes; self.source = source; self.appMinutes = appMinutes
    }
}
