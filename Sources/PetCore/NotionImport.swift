import Foundation

/// Notion → app task import (DESIGN.md §8b). Pure parsing + merge logic, no networking,
/// so the check suite can run it on canned JSON. The app's NotionService does the HTTP.

/// One row of the Notion "Tasks Tracker" database, already parsed.
public struct NotionTask: Equatable, Sendable {
    public var pageID: String
    public var title: String
    public var isDone: Bool
    public var due: Date?
    public var hoursLeft: Double?
    public var effort: String?
    public var tags: [String]
    /// Archived / in trash: treat as removed.
    public var isRemoved: Bool

    public init(pageID: String, title: String, isDone: Bool = false, due: Date? = nil,
                hoursLeft: Double? = nil, effort: String? = nil, tags: [String] = [],
                isRemoved: Bool = false) {
        self.pageID = pageID; self.title = title; self.isDone = isDone; self.due = due
        self.hoursLeft = hoursLeft; self.effort = effort; self.tags = tags; self.isRemoved = isRemoved
    }

    /// First guess for a new task: hours left, else the effort bucket, else 1h.
    public var guessMinutes: Double {
        if let h = hoursLeft, h > 0 { return h * 60 }
        return NotionImport.effortMinutes[effort?.lowercased() ?? ""] ?? NotionImport.defaultMinutes
    }
}

public enum NotionImport {
    public static let effortMinutes: [String: Double] = ["small": 30, "medium": 90, "large": 180]
    public static let defaultMinutes: Double = 60
    /// Names of the database's properties.
    public enum Prop {
        public static let title = "Task name", status = "Status", due = "Due date"
        public static let hours = "Approx Hours Left", effort = "Effort level", type = "Task type"
    }

    /// Database ID from a Notion link (or a bare ID). The ID is the 32 hex characters at the
    /// end of the path; `?v=` is a view ID and is ignored.
    public static func databaseID(from link: String) -> String? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = trimmed.split(separator: "?").first.map(String.init) ?? trimmed
        let last = path.split(separator: "/").last.map(String.init) ?? path
        let hex = last.replacingOccurrences(of: "-", with: "").lowercased()
        guard hex.count >= 32 else { return nil }
        let id = String(hex.suffix(32))
        return id.allSatisfy(\.isHexDigit) ? id : nil
    }

    /// Parses one page of a `POST /v1/databases/{id}/query` response.
    public static func parseQuery(_ data: Data, calendar: Calendar = .current)
        throws -> (tasks: [NotionTask], nextCursor: String?) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else {
            throw CocoaError(.coderReadCorrupt)
        }
        let next = (root["has_more"] as? Bool == true) ? root["next_cursor"] as? String : nil
        return (results.compactMap { parsePage($0, calendar: calendar) }, next)
    }

    /// Status names that count as finished.
    public static let doneNames: Set<String> = ["done", "complete", "completed", "finished"]

    /// Finds each column by its usual name first, then by type + a name hint, then by type
    /// alone, so other people's task databases work without renaming anything.
    static func parsePage(_ page: [String: Any], calendar: Calendar) -> NotionTask? {
        guard let id = page["id"] as? String,
              let props = (page["properties"] as? [String: Any])?
                .compactMapValues({ $0 as? [String: Any] }) else { return nil }
        func find(_ exact: String, type: String, hints: [String] = [], anyName: Bool = true) -> (name: String, value: [String: Any])? {
            if let v = props[exact] { return (exact, v) }
            let typed = props.filter { $0.value["type"] as? String == type }.sorted { $0.key < $1.key }
            if let hit = typed.first(where: { kv in hints.contains { kv.key.lowercased().contains($0) } }) {
                return (hit.key, hit.value)
            }
            return anyName ? typed.first.map { ($0.key, $0.value) } : nil
        }

        let title = ((find(Prop.title, type: "title")?.value["title"] as? [[String: Any]]) ?? [])
            .compactMap { $0["plain_text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Done: a Status column, else a checkbox (e.g. "Done ☑").
        var isDone = false
        if let st = find(Prop.status, type: "status")?.value,
           let name = (st["status"] as? [String: Any])?["name"] as? String {
            isDone = doneNames.contains(name.lowercased())
        } else if let cb = find("Done", type: "checkbox", hints: ["done", "complete"])?.value {
            isDone = cb["checkbox"] as? Bool == true
        }
        let dueStart = (find(Prop.due, type: "date", hints: ["due", "deadline"])?
            .value["date"] as? [String: Any])?["start"] as? String
        // Hours left / estimate. A column named in minutes is converted.
        var hours: Double?
        if let h = find(Prop.hours, type: "number", hints: ["hour", "estimate", "time", "duration", "min"], anyName: false),
           let n = h.value["number"] as? Double {
            hours = h.name.lowercased().contains("min") ? n / 60 : n
        }
        let effort = (find(Prop.effort, type: "select", hints: ["effort", "size"], anyName: false)?
            .value["select"] as? [String: Any])?["name"] as? String
        let tags = ((find(Prop.type, type: "multi_select", hints: ["type", "tag", "class", "course"])?
            .value["multi_select"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
        let removed = page["archived"] as? Bool == true || page["in_trash"] as? Bool == true

        return NotionTask(pageID: id, title: title, isDone: isDone,
                          due: dueStart.flatMap { parseDate($0, calendar: calendar) },
                          hoursLeft: hours, effort: effort, tags: tags, isRemoved: removed)
    }

    /// A database the API key can see (from `POST /v1/search`), for the setup picker.
    public struct Database: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }

    public static func parseSearch(_ data: Data) throws -> [Database] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { throw CocoaError(.coderReadCorrupt) }
        return results.compactMap { r in
            guard r["object"] as? String == "database", let id = r["id"] as? String else { return nil }
            let t = ((r["title"] as? [[String: Any]]) ?? []).compactMap { $0["plain_text"] as? String }.joined()
            return Database(id: id.replacingOccurrences(of: "-", with: ""), title: t.isEmpty ? "Untitled" : t)
        }
    }

    /// "2026-02-20" → 23:59 that day (local). Full ISO datetimes are used as-is.
    static func parseDate(_ s: String, calendar: Calendar) -> Date? {
        if s.count == 10 {
            let parts = s.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                      hour: 23, minute: 59))
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    public struct Summary: Equatable, Sendable {
        public var added = 0, updated = 0, removed = 0
        public init() {}
    }

    /// Merges a full fetch of the database into the app's data. `rows` must be the whole
    /// database: linked tasks missing from it count as removed.
    @discardableResult
    public static func merge(_ rows: [NotionTask], into data: inout AppData, now: Date) -> Summary {
        var summary = Summary()
        let live = rows.filter { !$0.isRemoved }
        let liveIDs = Set(live.map(\.pageID))

        for row in live {
            if let i = data.tasks.firstIndex(where: { $0.notionPageID == row.pageID }) {
                var t = data.tasks[i]
                t.title = row.title.isEmpty ? t.title : row.title
                t.due = row.due
                t.tags = row.tags
                if row.isDone, t.completedAt == nil {
                    // Close a running session for it, like Store.complete does.
                    if let s = data.sessions.firstIndex(where: { $0.taskID == t.id && $0.end == nil }) {
                        data.sessions[s].end = now
                    }
                    t.completedAt = now
                } else if !row.isDone, t.completedAt != nil {
                    t.completedAt = nil
                }
                // Hours left changed in Notion: never touch the guess (training data);
                // schedule "tracked so far + what's left" as a just-this-once override.
                if let h = row.hoursLeft, h != t.notionHoursLeft {
                    let tracked = data.sessions.filter { $0.taskID == t.id }
                        .reduce(0) { $0 + $1.minutes(now: now) }
                    t.overrideMinutes = max(1, tracked + h * 60)
                    t.notionHoursLeft = h
                }
                if t != data.tasks[i] { data.tasks[i] = t; summary.updated += 1 }
            } else if !row.isDone, !row.title.isEmpty {
                var t = PetTask(title: row.title, tags: row.tags, guessMinutes: row.guessMinutes,
                                due: row.due, createdAt: now)
                t.notionPageID = row.pageID
                t.notionHoursLeft = row.hoursLeft
                data.tasks.append(t)
                summary.added += 1
            }
        }

        // Gone from Notion: delete if never worked on, else keep it as a normal app task.
        for t in data.tasks where t.notionPageID.map({ !liveIDs.contains($0) }) ?? false {
            if data.sessions.contains(where: { $0.taskID == t.id }) {
                if let i = data.tasks.firstIndex(where: { $0.id == t.id }) {
                    data.tasks[i].notionPageID = nil
                    data.tasks[i].notionHoursLeft = nil
                }
            } else {
                data.tasks.removeAll { $0.id == t.id }
            }
            summary.removed += 1
        }
        return summary
    }
}
