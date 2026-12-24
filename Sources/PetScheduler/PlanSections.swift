import AppKit
import SwiftUI
import PetCore

// Sections about the plan: Today timeline, warnings, calendar connection, plan settings.
// Shared by the menu bar panel and the main window (see MenuPanel.swift).

// MARK: - Today timeline

/// Today's remaining items in time order: fixed events (grey) and planned blocks (teal).
struct TodaySection: View {
    @Environment(Store.self) private var store
    let now: Date

    private struct Item: Identifiable {
        enum Kind { case event, block(taskID: UUID) }
        let id: String
        let start: Date
        let end: Date
        let title: String
        let isAllDay: Bool
        let kind: Kind
    }

    var body: some View {
        let cal = Calendar.current
        let blocks = store.plan?.blocks ?? []
        let items = todayItems(blocks: blocks, cal: cal)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now) ?? now
        let tomorrowBlocks = blocks.filter { cal.isDate($0.start, inSameDayAs: tomorrow) }

        VStack(alignment: .leading, spacing: 6) {
            Text("Today").font(.caption).foregroundStyle(.secondary)
            if store.openTasks.isEmpty {
                Text("Tell me what you need to do and I'll plan it ✨")
                    .font(.callout).foregroundStyle(.secondary)
            } else if !items.contains(where: { if case .block = $0.kind { true } else { false } }) {
                Text("Nothing more planned today.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(items) { item in row(item) }
            if !tomorrowBlocks.isEmpty {
                let total = tomorrowBlocks.reduce(0) { $0 + $1.minutes }
                Text("Tomorrow: \(tomorrowBlocks.count) block\(tomorrowBlocks.count == 1 ? "" : "s") planned · \(Fmt.duration(total))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func todayItems(blocks: [PlannedBlock], cal: Calendar) -> [Item] {
        let endOfToday = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        let isToday = { (start: Date, end: Date) in end > now && start < endOfToday }

        let events = store.fixedEvents.filter { isToday($0.start, $0.end) }.map {
            Item(id: "e-\($0.id)", start: $0.start, end: $0.end, title: $0.title,
                 isAllDay: $0.isAllDay, kind: .event)
        }
        let planned = blocks.filter { isToday($0.start, $0.end) }.map {
            Item(id: "b-\($0.taskID)-\($0.start.timeIntervalSince1970)", start: $0.start, end: $0.end,
                 title: store.task($0.taskID)?.title ?? "Task", isAllDay: false,
                 kind: .block(taskID: $0.taskID))
        }
        // All-day items first, then by start time.
        return (events + planned).sorted {
            $0.isAllDay != $1.isAllDay ? $0.isAllDay : $0.start < $1.start
        }
    }

    @ViewBuilder
    private func row(_ item: Item) -> some View {
        let time = item.isAllDay ? "All day" : Fmt.timeRange(item.start, item.end)
        switch item.kind {
        case .event:
            Text("\(time) · \(item.title)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
        case .block(let taskID):
            let running = store.activeSession?.taskID == taskID
            let happening = item.start <= now && now < item.end
            HStack(spacing: 6) {
                Text("\(time) · 🐾 \(item.title)").font(.callout).lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    running ? store.stopActive() : store.start(taskID: taskID)
                } label: {
                    Image(systemName: running ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.borderless)
                .help(running ? "Stop" : "Start this task")
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.teal.opacity(happening ? 0.28 : 0.15), in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                // Outline the block that's happening right now.
                if happening { RoundedRectangle(cornerRadius: 5).stroke(Color.teal.opacity(0.7)) }
            }
        }
    }
}

// MARK: - Warnings

/// Gentle heads-ups from the planner ("can't fit X before Thu…"). Deliberately not red.
struct WarningsSection: View {
    @Environment(Store.self) private var store

    var body: some View {
        let warnings = store.plan?.warnings ?? []
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(warnings.enumerated()), id: \.offset) { _, w in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("💭")
                        Text(w.message).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.caption)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

// MARK: - Calendar connection

struct CalendarSection: View {
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Calendar").font(.caption).foregroundStyle(.secondary)
            switch calendar.access {
            case .notDetermined:
                Button("Connect Google Calendar") {
                    Task { await calendar.connect() }
                }
                Text("Tip: add your Google account in the Calendar app first (Settings → Accounts)")
                    .font(.caption).foregroundStyle(.secondary)
            case .denied:
                Text("Calendar access is off.").font(.callout)
                Button("Open Privacy Settings…") { calendar.openPrivacySettings() }
            case .granted:
                if !calendar.hasSyncedAccount {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("**No Google account on this Mac**, so your plan can't reach Google Calendar.")
                        Text("Add it: **Calendar app → Settings → Accounts → +** → Google, and tick Calendars. If the Google sign-in page won't load, set **Safari** as your default browser for a minute (Desktop & Dock → Default web browser).")
                        Button("Open Internet Accounts…") { calendar.openInternetAccounts() }
                    }
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                    .padding(6).background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                }
                Toggle("Put my plan in Google Calendar", isOn: Binding(
                    get: { calendar.writeEnabled },
                    set: { calendar.setWriteEnabled($0) }))
                    .toggleStyle(.switch)
                if calendar.writeEnabled && !calendar.planCalendars.isEmpty {
                    Picker("Plan goes to", selection: Binding(
                        get: { calendar.planCalendarID ?? "" },
                        set: { calendar.setPlanCalendar($0) })) {
                        if calendar.planCalendarID == nil { Text("Choose…").tag("") }
                        ForEach(calendar.planCalendars) { c in
                            Text("\(c.title) · \(c.sourceTitle)").tag(c.id)
                        }
                    }
                    Text("A calendar just for the plan is tidiest. The app only ever changes events it made.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if calendar.hasSyncedAccount && calendar.planIsLocalOnly {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("This calendar isn't in your Google account, so the plan won't show in Google Calendar. Create a calendar there (any name, e.g. \"Pet Scheduler\"), wait a minute, then pick it above.")
                            Button("Create one in Google Calendar ↗") { calendar.openCreateGoogleCalendar() }
                        }
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                        .padding(6).background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                if let status = calendar.syncStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .controlSize(.small)
    }
}

// MARK: - Notion import (§8b)

struct NotionSection: View {
    @Environment(NotionService.self) private var notion
    @State private var token = ""
    @State private var databases: [NotionImport.Database] = []
    @State private var chosenID = ""
    @State private var error: String?
    @State private var busy = false
    @State private var showingSetup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notion").font(.caption).foregroundStyle(.secondary)
            if notion.isConnected {
                HStack {
                    Button(notion.isSyncing ? "Syncing…" : "Sync now") { Task { await notion.sync() } }
                        .disabled(notion.isSyncing)
                    Button("Disconnect") { notion.disconnect() }
                }
                if let s = notion.status {
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            } else if showingSetup {
                VStack(alignment: .leading, spacing: 4) {
                    Text("**1. Get an API key.** Click below, then **New integration** → pick your workspace → **Save**. Copy the key (starts with `ntn_`).")
                    Link("Open Notion integrations ↗", destination: URL(string: "https://www.notion.so/profile/integrations")!)
                    Text("**2. Let it see your tasks.** Open your task database in Notion → **•••** (top right) → **Connections** → add the integration you just made.")
                    Text("**3. Paste the key** and press **Find my databases**.")
                }
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                SecureField("Notion API key (ntn_…)", text: $token)
                    .onSubmit(findDatabases)
                if databases.isEmpty {
                    HStack {
                        Button(busy ? "Looking…" : "Find my databases", action: findDatabases).disabled(busy)
                        Button("Cancel", action: reset)
                    }
                } else {
                    Picker("Tasks are in", selection: $chosenID) {
                        ForEach(databases) { Text($0.title).tag($0.id) }
                    }
                    HStack {
                        Button(busy ? "Connecting…" : "Connect") {
                            busy = true
                            Task {
                                error = await notion.connect(token: token, databaseID: chosenID)
                                busy = false
                                if error == nil { reset() }
                            }
                        }
                        .disabled(busy || chosenID.isEmpty)
                        Button("Cancel", action: reset)
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            } else {
                Button("Import tasks from Notion…") { showingSetup = true }
            }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.small)
    }

    private func findDatabases() {
        busy = true; error = nil
        Task {
            switch await notion.findDatabases(token: token) {
            case .success(let dbs):
                databases = dbs
                // Guess the task database: one named like "task", else the first.
                chosenID = (dbs.first { $0.title.lowercased().contains("task") } ?? dbs[0]).id
            case .failure(let e):
                error = e.message
            }
            busy = false
        }
    }

    private func reset() {
        token = ""; databases = []; chosenID = ""; error = nil; busy = false; showingSetup = false
    }
}

// MARK: - Plan settings

struct PlanSettingsSection: View {
    @Environment(Store.self) private var store
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        let s = store.planSettings
        DisclosureGroup("Plan settings") {
            VStack(alignment: .leading, spacing: 6) {
                // The day can end after midnight (up to 4am), but must end before it starts again.
                Stepper("Day starts: \(Fmt.hour(s.dayStartHour))",
                        value: setting(\.dayStartHour),
                        in: max(0, s.dayEndHour - 23)...max(max(0, s.dayEndHour - 23), min(23, s.dayEndHour - 1)))
                Stepper("Day ends: \(Fmt.hour(s.dayEndHour))",
                        value: setting(\.dayEndHour),
                        in: (s.dayStartHour + 1)...min(PlanSettings.maxDayEndHour, s.dayStartHour + 23))
                Stepper("Hard work cap: \(Fmt.duration(s.maxHardMinutesPerDay))/day",
                        value: hardCapHours, in: 0.5...16, step: 0.5)
                Stepper("Longest block: \(Fmt.duration(s.maxBlockMinutes))",
                        value: setting(\.maxBlockMinutes), in: 15...240, step: 15)

                if calendar.access == .granted && !calendar.calendars.isEmpty {
                    Text("Busy calendars").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                    ForEach(calendar.calendars) { c in
                        Toggle(isOn: Binding(get: { c.isBusy }, set: { calendar.setBusy(c.id, $0) })) {
                            HStack(spacing: 4) {
                                Circle().fill(c.color).frame(width: 8, height: 8)
                                Text(c.title).lineLimit(1)
                                Text(c.sourceTitle).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .controlSize(.small)
    }

    /// A Binding into one field of PlanSettings. PlanSettings is a value type owned by the
    /// Store, so "setting" means: copy, change the field, hand the whole struct back.
    private func setting<V>(_ keyPath: WritableKeyPath<PlanSettings, V>) -> Binding<V> {
        Binding(
            get: { store.planSettings[keyPath: keyPath] },
            set: { newValue in
                var s = store.planSettings
                s[keyPath: keyPath] = newValue
                store.updatePlanSettings(s)
            })
    }

    /// The core stores minutes; the stepper works in hours.
    private var hardCapHours: Binding<Double> {
        Binding(
            get: { store.planSettings.maxHardMinutesPerDay / 60 },
            set: { hours in
                var s = store.planSettings
                s.maxHardMinutesPerDay = hours * 60
                store.updatePlanSettings(s)
            })
    }
}

// MARK: - Layout helper

/// A ScrollView that is as tall as its content, up to `maxHeight`, then scrolls.
///
/// A bare ScrollView has no natural height (it takes whatever it's offered), and a
/// MenuBarExtra window or a `.contentSize` window offers nothing useful, so the panel would
/// collapse. We measure the content and set the height explicitly.
struct FittedScroll<Content: View>: View {
    var maxHeight: CGFloat = 640
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView(.vertical) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(height: min(max(contentHeight, 1), maxHeight))
    }
}

// MARK: - Your day (just for you: real numbers, no energy/hunger guesses)

/// Today's measured numbers: when you got up (from Mac idle time, else a 7:00 guess), tracked
/// hard and easy work, breaks, and class/meeting time from the calendar.
struct DaySection: View {
    @Environment(Store.self) private var store
    let now: Date
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.cozy.rawValue
    private var theme: AppTheme { AppTheme(rawValue: themeRaw) ?? .cozy }

    var body: some View {
        let f = StatsEngine.features(data: store.data, at: now, events: store.fixedEvents)
        let measured = store.data.events.contains { $0.kind == .wokeUp && $0.at == f.dayStart }
        VStack(alignment: .leading, spacing: 6) {
            Text("Your day").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                tile("Up since", Fmt.clock(f.dayStart),
                     measured ? Fmt.duration(f.awakeHours * 60) + " awake" : "a guess: no wake-up seen yet")
                tile("Hard work", Fmt.duration(f.hardHours * 60), "tracked today")
                tile("Easy work", Fmt.duration(f.easyHours * 60), "tracked today")
                tile("Breaks", "\(Int(f.breaks))",
                     f.busyHours > 0 ? Fmt.duration(f.busyHours * 60) + " in class/meetings" : "from time away")
            }
        }
    }

    private func tile(_ label: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.ink.opacity(0.5), lineWidth: 1.5))
        .foregroundStyle(theme.ink)
        .accessibilityElement(children: .combine)
    }
}
