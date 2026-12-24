import AppKit
import SwiftUI
import PetCore

// The app's two layouts, built from the same section views:
// - MenuPanel: one narrow column under the menu bar icon.
// - MainWindowContent: two columns (today on the left, tasks + settings on the right).
// Sections live below and in PlanSections.swift.

/// The dropdown panel under the menu bar icon.
struct MenuPanel: View {
    @Environment(Store.self) private var store
    @Environment(Ticker.self) private var ticker
    @Environment(CalendarService.self) private var calendar
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.cozy.rawValue
    @AppStorage(PetPrefs.showInApp) private var showPetInApp = true

    var body: some View {
        // Read the ticker here so the whole panel refreshes on each tick. Date() covers
        // re-renders caused by store changes between ticks.
        let now = max(ticker.now, Date())
        let stats = store.stats(now: now)

        // Scrolls once it gets taller than ~640pt, so it still fits on a laptop screen.
        FittedScroll(maxHeight: 640) {
            VStack(alignment: .leading, spacing: 12) {
                if showPetInApp {
                    PetHeader(stats: stats, mood: store.petMood(now: now),
                              message: store.petLine(mood: store.petMood(now: now), now: now))
                }
                DaySection(now: now)
                Divider()
                NowSection(now: now)
                TodaySection(now: now)
                WarningsSection()
                Divider()
                TaskList(now: now)
                Divider()
                AddTaskForm()
                Divider()
                if PetFeatures.showStats {
                    CheckInSection()
                    Divider()
                }
                CalendarSection()
                NotionSection()
                AppearanceSection()
                PlanSettingsSection()
                Divider()
                Footer()
            }
            .padding(14)
        }
        .frame(width: 340)
        .themed(AppTheme(rawValue: themeRaw) ?? .cozy)
        .onAppear { calendar.refresh() }
    }
}

/// The main window: same sections, side by side.
struct MainWindowContent: View {
    @Environment(Store.self) private var store
    @Environment(Ticker.self) private var ticker
    @Environment(CalendarService.self) private var calendar
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.cozy.rawValue
    @AppStorage(PetPrefs.showInApp) private var showPetInApp = true

    var body: some View {
        let now = max(ticker.now, Date())
        let stats = store.stats(now: now)

        HStack(alignment: .top, spacing: 0) {
            FittedScroll(maxHeight: 640) {
                VStack(alignment: .leading, spacing: 12) {
                    if showPetInApp {
                        PetHeader(stats: stats, mood: store.petMood(now: now),
                                  message: store.petLine(mood: store.petMood(now: now), now: now))
                    }
                    Divider()
                    NowSection(now: now)
                    TodaySection(now: now)
                    WarningsSection()
                    if PetFeatures.showStats {
                        Divider()
                        CheckInSection()
                    }
                    Divider()
                    DaySection(now: now)
                }
                .padding(14)
            }
            .frame(width: 360)

            Divider()

            FittedScroll(maxHeight: 640) {
                VStack(alignment: .leading, spacing: 12) {
                    TaskList(now: now)
                    Divider()
                    AddTaskForm()
                    Divider()
                    CalendarSection()
                    NotionSection()
                    AppearanceSection()
                    PlanSettingsSection()
                    Divider()
                    Footer()
                }
                .padding(14)
            }
            .frame(width: 360)
        }
        .themed(AppTheme(rawValue: themeRaw) ?? .cozy)
        .onAppear { calendar.refresh() }
    }
}

// MARK: - 1. Pet header

struct PetHeader: View {
    let stats: PetStats
    /// The pet's current speech-bubble line (same one the desktop pet shows).
    let mood: PetMood
    let message: String
    @AppStorage(PetSpecies.storageKey) private var speciesRaw = PetSpecies.cat.rawValue
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.cozy.rawValue

    var body: some View {
        let species = PetSpecies(rawValue: speciesRaw) ?? .cat
        VStack(alignment: .leading, spacing: 8) {
            PetRoomView(species: species, mood: mood)
                .overlay(Rectangle().strokeBorder((AppTheme(rawValue: themeRaw) ?? .cozy).ink, lineWidth: 2))
            HStack(alignment: .firstTextBaseline) {
                Text(species.name).font(.headline)
                Spacer()
                if PetFeatures.showStats {
                    Text(Fmt.moodName(mood).lowercased()).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if PetFeatures.showStats {
                StatBar(label: "Energy", value: stats.energy, tint: Color(hex: 0x6E9B5A))
                StatBar(label: "Hunger", value: stats.hunger, tint: Color(hex: 0xE9A23B))
            }
            Text("“\(message)”")
                .font(.caption.italic())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if PetFeatures.showStats { DisclosureGroup("Why?") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(stats.reasons.enumerated()), id: \.offset) { _, reason in
                        Text("• \(reason)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption) }
        }
    }
}

struct StatBar: View {
    let label: String
    let value: Double
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).frame(width: 46, alignment: .leading)
            ProgressView(value: min(100, max(0, value)), total: 100).tint(tint)
            Text("\(Int(value.rounded()))").font(.caption.monospacedDigit()).frame(width: 26, alignment: .trailing)
        }
    }
}

// MARK: - 2. Now

struct NowSection: View {
    @Environment(Store.self) private var store
    let now: Date

    var body: some View {
        if let session = store.activeSession, let task = store.task(session.taskID) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Now").font(.caption).foregroundStyle(.secondary)
                    Text(task.title).font(.body.weight(.medium)).lineLimit(1)
                    Text("\(Fmt.elapsed(session.minutes(now: now))) this session · "
                         + "\(Fmt.elapsed(store.actualMinutes(taskID: task.id, now: now))) total")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Stop") { store.stopActive() }
                Button("Done") { store.complete(taskID: task.id) }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            HStack {
                Text("Nothing running").foregroundStyle(.secondary)
                Spacer()
            }
        }
    }
}

// MARK: - 3. Tasks

struct TaskList: View {
    @Environment(Store.self) private var store
    let now: Date

    var body: some View {
        let tasks = store.openTasks
        VStack(alignment: .leading, spacing: 6) {
            Text("Tasks").font(.caption).foregroundStyle(.secondary)
            if tasks.isEmpty {
                Text("No open tasks — nice.").font(.callout).foregroundStyle(.secondary)
            } else {
                // No inner ScrollView: the whole panel scrolls (FittedScroll), and a scroll
                // view nested inside another one is awkward to use.
                rows(tasks)
            }
        }
    }

    private func rows(_ tasks: [PetTask]) -> some View {
        VStack(spacing: 8) {
            ForEach(tasks) { task in
                TaskRow(task: task, now: now)
            }
        }
    }
}

struct TaskRow: View {
    @Environment(Store.self) private var store
    let task: PetTask
    let now: Date

    @State private var editingOverride = false
    @State private var overrideText = ""
    /// Recurring tasks only: false = just this once, true = change the default for this title.
    @State private var overrideAsDefault = false
    @State private var confirmingDelete = false
    @State private var editingTask = false

    var body: some View {
        let running = store.activeSession?.taskID == task.id
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(task.title).lineLimit(1)
                if task.isRecurring {
                    Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    running ? store.stopActive() : store.start(taskID: task.id)
                } label: {
                    Image(systemName: running ? "pause.fill" : "play.fill")
                }
                .help(running ? "Stop" : "Start")
                Button { store.complete(taskID: task.id) } label: {
                    Image(systemName: "checkmark")
                }
                .help("Done")
                Menu {
                    // Notion owns imported tasks' fields; an edit here would be undone on sync.
                    if task.notionPageID == nil {
                        Button("Edit…") { editingTask = true }
                        Divider()
                    }
                    Button("Set override…") {
                        // Start on whichever kind is active (the per-task override wins).
                        let def = store.recurringDefault(for: task)
                        overrideAsDefault = task.overrideMinutes == nil && def != nil
                        overrideText = (task.overrideMinutes ?? def).map(Fmt.duration) ?? ""
                        editingOverride = true
                    }
                    Button(task.isRecurring ? "Clear just-this-once" : "Clear override") {
                        store.setOverride(taskID: task.id, minutes: nil)
                    }
                    .disabled(task.overrideMinutes == nil)
                    if task.isRecurring {
                        Button("Clear default") { store.setRecurringDefault(taskID: task.id, minutes: nil) }
                            .disabled(store.recurringDefault(for: task) == nil)
                    }
                    Divider()
                    Button("Delete…") { confirmingDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .buttonStyle(.borderless)

            Text(detailLine).font(.caption).foregroundStyle(.secondary).lineLimit(2)

            if editingTask {
                AddTaskForm(editing: task) { editingTask = false }
                    .padding(6)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            }
            if editingOverride { overrideEditor }
            if confirmingDelete { deleteConfirm }
        }
        .padding(.vertical, 2)
        .background(running ? Color.accentColor.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
    }

    /// Tags · due · plan, e.g. "pset, 15-122 · due in 2 days · Plan: 1h30 (calibrating)"
    private var detailLine: String {
        var parts: [String] = []
        if !task.tags.isEmpty { parts.append(task.tags.joined(separator: ", ")) }
        if let due = task.due { parts.append(Fmt.due(due, now: now)) }
        let p = store.prediction(for: task, now: now)
        if p.source == .override || p.source == .recurringDefault {
            // Recurring tasks have two kinds of override, so say which one is active.
            let kind = task.isRecurring ? " (\(Fmt.source(p.source)))" : ""
            parts.append("You set: \(Fmt.duration(p.minutes))\(kind) · App predicts: \(Fmt.duration(p.appMinutes))")
        } else {
            parts.append("Plan: \(Fmt.duration(p.minutes)) (\(Fmt.source(p.source)))")
        }
        let tracked = store.actualMinutes(taskID: task.id, now: now)
        if tracked >= 1 { parts.append("tracked \(Fmt.elapsed(tracked))") }
        return parts.joined(separator: " · ")
    }

    private var overrideEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            if task.isRecurring {
                Picker("Kind", selection: $overrideAsDefault) {
                    Text("Just this once").tag(false)
                    Text("Change default").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if overrideAsDefault {
                    Text("For every “\(task.title)”, now and later")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack(spacing: 6) {
                TextField("e.g. 1h30", text: $overrideText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveOverride)
                Button("Save", action: saveOverride)
                    .disabled(Fmt.parseMinutes(overrideText) == nil)
                Button("Cancel") { editingOverride = false }
            }
        }
        .controlSize(.small)
    }

    private func saveOverride() {
        guard let m = Fmt.parseMinutes(overrideText) else { return }
        if task.isRecurring && overrideAsDefault {
            store.setRecurringDefault(taskID: task.id, minutes: m)
        } else {
            store.setOverride(taskID: task.id, minutes: m)
        }
        editingOverride = false
    }

    private var deleteConfirm: some View {
        HStack(spacing: 6) {
            Text("Delete this task and its tracked time?").font(.caption)
            Spacer()
            Button("Delete") { store.deleteTask(taskID: task.id) }
            Button("Keep") { confirmingDelete = false }
        }
        .controlSize(.small)
    }
}

// MARK: - 5. Check-ins

struct CheckInSection: View {
    @Environment(Store.self) private var store
    @Environment(Ticker.self) private var ticker

    @State private var confirmation: String?
    @State private var confirmationID = 0
    /// The check-in the Undo button would remove (nil = no Undo shown).
    @State private var undoCheckIn: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Energy?").font(.callout)
                Spacer()
                ForEach(1...5, id: \.self) { rating in
                    Button("\(rating)") {
                        confirm("Energy \(rating) noted", undo: store.logEnergy(rating: rating))
                    }
                    .frame(minWidth: 26)
                }
            }
            // Wake-ups and breaks are detected from Mac idle time, and meals are assumed at
            // usual mealtimes, so these are only for corrections, tucked away in a menu.
            HStack(spacing: 6) {
                Text("Wake-ups & breaks are automatic")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Menu("Fix") {
                    Button("🍽 I just ate") { confirm("Yum, noted", undo: store.log(.meal)) }
                    Button("☕️ I took a break") { confirm("Enjoy the break", undo: store.log(.breakTaken)) }
                    Button("☀️ I just woke up") { confirm("Good morning!", undo: store.log(.wokeUp)) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            // Fixed-height slot so the panel doesn't jump when the message appears.
            HStack(spacing: 6) {
                Text(confirmation ?? " ")
                    .font(.caption)
                    .foregroundStyle(.green)
                Spacer()
                if let id = undoCheckIn {
                    Button("Undo") {
                        store.removeCheckIn(id: id)
                        confirm("Undone")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
            .frame(height: 16)
            .animation(.easeInOut(duration: 0.2), value: confirmation)
        }
        .controlSize(.small)
    }

    /// Shows the message; with `undo`, also an Undo button for that check-in for 10 seconds.
    private func confirm(_ message: String, undo checkInID: UUID? = nil) {
        ticker.refresh()
        confirmationID += 1
        let id = confirmationID
        confirmation = "✓ " + message
        undoCheckIn = checkInID
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(checkInID == nil ? 1.8 : 10))
            // Only clear if no newer tap replaced the message meanwhile.
            if confirmationID == id { confirmation = nil; undoCheckIn = nil }
        }
    }
}

// MARK: - 6. Footer

struct Footer: View {
    @Environment(DesktopPetController.self) private var pet

    var body: some View {
        HStack {
            // The controller isn't a plain stored value, so build a Binding by hand.
            Toggle("Show desktop pet", isOn: Binding(get: { pet.isShown }, set: { pet.setShown($0) }))
                .toggleStyle(.switch)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
        .controlSize(.small)
    }
}
