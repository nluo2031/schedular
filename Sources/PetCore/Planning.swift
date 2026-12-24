import Foundation

/// A fixed event from my calendar (class, meeting). Read-only input to the planner and stats.
/// Not persisted: the calendar is the source of truth (DESIGN.md §3, "one source of truth").
public struct FixedEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
    }
}

/// Knobs for the planner. Stored in AppData (optional field so old data files still load).
public struct PlanSettings: Codable, Hashable, Sendable {
    /// Earliest hour work may be scheduled (local time).
    public var dayStartHour: Int = 9
    /// Latest hour work may end.
    public var dayEndHour: Int = 23
    /// Latest allowed day end: 4am the next morning.
    public static let maxDayEndHour = 28
    /// Burnout cap: max minutes of *hard* work planned per day (tracked + planned).
    public var maxHardMinutesPerDay: Double = 300
    /// Longest single block before a forced gap.
    public var maxBlockMinutes: Double = 90
    /// Don't create blocks shorter than this (except a task's final remainder).
    public var minBlockMinutes: Double = 25
    /// Breathing room after every event and block.
    public var gapMinutes: Double = 10
    /// How far ahead to plan.
    public var horizonDays: Int = 7

    public init() {}
}

public struct PlannedBlock: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var taskID: UUID
    public var start: Date
    public var end: Date

    public init(id: UUID = UUID(), taskID: UUID, start: Date, end: Date) {
        self.id = id; self.taskID = taskID; self.start = start; self.end = end
    }

    public var minutes: Double { end.timeIntervalSince(start) / 60 }
}

public struct PlanWarning: Hashable, Sendable {
    public var taskID: UUID
    /// Friendly, no-guilt wording, e.g. "Can't fit all of 15-122 lab before Thu under your 5h/day cap — 1h20 short."
    public var message: String

    public init(taskID: UUID, message: String) { self.taskID = taskID; self.message = message }
}

public struct Plan: Sendable, Equatable {
    public var blocks: [PlannedBlock]
    public var warnings: [PlanWarning]
    public var createdAt: Date

    public init(blocks: [PlannedBlock], warnings: [PlanWarning], createdAt: Date) {
        self.blocks = blocks; self.warnings = warnings; self.createdAt = createdAt
    }

    /// The block happening at `now`, or the next upcoming one.
    public func current(now: Date) -> PlannedBlock? {
        blocks.sorted { $0.start < $1.start }.first { $0.end > now }
    }
}

// Scheduler.plan lives in Scheduler.swift.
