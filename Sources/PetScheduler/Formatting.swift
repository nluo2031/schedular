import Foundation
import PetCore

/// Pure string helpers for the UI. No views here, so they're easy to reason about.
enum Fmt {
    /// Face shown in the menu bar, panel header and desktop pet.
    static func face(_ mood: PetMood) -> String {
        switch mood {
        case .fine: "😊"
        case .tired: "😴"
        case .hungry: "🤤"
        case .exhausted: "😵"
        }
    }

    static func moodName(_ mood: PetMood) -> String {
        switch mood {
        case .fine: "Doing fine"
        case .tired: "A bit tired"
        case .hungry: "Getting hungry"
        case .exhausted: "Needs rest"
        }
    }

    /// 45 -> "45m", 90 -> "1h30", 120 -> "2h".
    static func duration(_ minutes: Double) -> String {
        let m = max(0, Int(minutes.rounded()))
        if m < 60 { return "\(m)m" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h)h" : "\(h)h\(String(format: "%02d", r))"
    }

    /// Clock-style elapsed time: 23 -> "0:23", 75 -> "1:15".
    static func elapsed(_ minutes: Double) -> String {
        let m = max(0, Int(minutes))
        return "\(m / 60):\(String(format: "%02d", m % 60))"
    }

    /// Wall-clock time without AM/PM: "2:00" (or "14:00" in 24-hour locales).
    /// Plan-day hours: 9 → "9:00", 24 → "midnight", 26 → "2:00 after midnight".
    static func hour(_ h: Int) -> String {
        switch h {
        case 24: "midnight"
        case 25...: "\(h - 24):00 after midnight"
        default: "\(h):00"
        }
    }

    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    }

    /// "10:00–11:20"
    static func timeRange(_ start: Date, _ end: Date) -> String {
        "\(clock(start))–\(clock(end))"
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    /// Friendly, guilt-free due text: "due in 2 days" / "was due 3 hr. ago".
    static func due(_ date: Date, now: Date) -> String {
        let rel = relative.localizedString(for: date, relativeTo: now)
        return date < now ? "was due \(rel)" : "due \(rel)"
    }

    static func source(_ s: PredictionSource) -> String {
        switch s {
        case .calibration: "calibrating"
        case .multiplier: "learned"
        case .regression: "regression"
        case .recurring: "recent avg"
        case .override: "just this once"
        case .recurringDefault: "your default"
        }
    }

    /// Accepts "90", "90m", "45 min", "1h", "1h30", "1h 30m", "1.5h", "1:30". Returns minutes, or nil.
    static func parseMinutes(_ input: String) -> Double? {
        var s = input.lowercased().replacingOccurrences(of: " ", with: "")
        if s.isEmpty { return nil }
        for suffix in ["mins", "min", "m"] where s.hasSuffix(suffix) {
            s.removeLast(suffix.count)
            break
        }
        var result: Double?
        if let colon = s.firstIndex(of: ":") {
            // "1:30"
            let h = Double(s[..<colon]), m = Double(s[s.index(after: colon)...])
            if let h, let m { result = h * 60 + m }
        } else if let hIdx = s.firstIndex(of: "h") {
            // "1h", "1h30", "1.5h"
            let hours = Double(s[..<hIdx])
            let rest = s[s.index(after: hIdx)...]
            let mins = rest.isEmpty ? 0 : Double(rest)
            if let hours, let mins { result = hours * 60 + mins }
        } else {
            result = Double(s)
        }
        guard let r = result, r > 0, r.isFinite else { return nil }
        return r
    }

    /// "pset, 15-122 ,," -> ["pset", "15-122"]
    static func parseTags(_ input: String) -> [String] {
        input.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
