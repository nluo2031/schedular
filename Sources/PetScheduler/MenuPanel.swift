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

    var body: some View {
        // Read the ticker here so the whole panel refreshes on each tick. Date() covers
        // re-renders caused by store changes between ticks.
        let now = max(ticker.now, Date())
        let stats = store.stats(now: now)

        // Scrolls once it gets taller than ~640pt, so it still fits on a laptop screen.
        FittedScroll(maxHeight: 640) {
            VStack(alignment: .leading, spacing: 12) {
                PetHeader(stats: stats, message: store.petLine(mood: stats.mood, now: now))
                Divider()
                NowSection(now: now)
                TodaySection(now: now)
                WarningsSection()
                Divider()
                TaskList(now: now)
                Divider()
                AddTaskForm()
                Divider()
                CheckInSection()
                Divider()
                CalendarSection()
                PlanSettingsSection()
                Divider()
                Footer()
            }
            .padding(14)
        }
        .frame(width: 340)
        .onAppear { calendar.refresh() }
    }
}

/// The main window: same sections, side by side.
struct MainWindowContent: View {
    @Environment(Store.self) private var store
    @Environment(Ticker.self) private var ticker
    @Environment(CalendarService.self) private var calendar

    var body: some View {
        let now = max(ticker.now, Date())
        let stats = store.stats(now: now)

        HStack(alignment: .top, spacing: 0) {
            FittedScroll(maxHeight: 640) {
                VStack(alignment: .leading, spacing: 12) {
                    PetHeader(stats: stats, message: store.petLine(mood: stats.mood, now: now))
                    Divider()
                    NowSection(now: now)
                    TodaySection(now: now)
                    WarningsSection()
                    Divider()
                    CheckInSection()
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
                    PlanSettingsSection()
                    Divider()
                    Footer()
                }
                .padding(14)
            }
            .frame(width: 360)
        }
        .onAppear { calendar.refresh() }
    }
}

// MARK: - 1. Pet header

struct PetHeader: View {
    let stats: PetStats
    /// The pet's current speech-bubble line (same one the desktop pet shows).
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(Fmt.face(stats.mood)).font(.system(size: 44))
                VStack(alignment: .leading, spacing: 6) {
                    Text(Fmt.moodName(stats.mood)).font(.headline)
                    StatBar(label: "Energy", value: stats.energy, tint: .teal)
                    StatBar(label: "Hunger", value: stats.hunger, tint: .orange)
                }
            }
            Text("“\(message)”")
                .font(.caption.italic())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Why?") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(stats.reasons.enumerated()), id: \.offset) { _, reason in
                        Text("• \(reason)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption)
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
    @State private var confirmingDelete = false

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
                    Button("Set override…") {
                        overrideText = task.overrideMinutes.map(Fmt.duration) ?? ""
                        editingOverride = true
                    }
                    Button("Clear override") { store.setOverride(taskID: task.id, minutes: nil) }
                        .disabled(task.overrideMinutes == nil)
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
        if let o = task.overrideMinutes {
            parts.append("You set: \(Fmt.duration(o)) · App predicts: \(Fmt.duration(p.appMinutes))")
        } else {
            parts.append("Plan: \(Fmt.duration(p.minutes)) (\(Fmt.source(p.source)))")
        }
        let tracked = store.actualMinutes(taskID: task.id, now: now)
        if tracked >= 1 { parts.append("tracked \(Fmt.elapsed(tracked))") }
        return parts.joined(separator: " · ")
    }

    private var overrideEditor: some View {
        HStack(spacing: 6) {
            TextField("e.g. 1h30", text: $overrideText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(saveOverride)
            Button("Save", action: saveOverride)
                .disabled(Fmt.parseMinutes(overrideText) == nil)
            Button("Cancel") { editingOverride = false }
        }
        .controlSize(.small)
    }

    private func saveOverride() {
        guard let m = Fmt.parseMinutes(overrideText) else { return }
        store.setOverride(taskID: task.id, minutes: m)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Energy?").font(.callout)
                Spacer()
                ForEach(1...5, id: \.self) { rating in
                    Button("\(rating)") {
                        store.logEnergy(rating: rating)
                        confirm("Energy \(rating) noted")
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
                    Button("🍽 I just ate") { store.log(.meal); confirm("Yum, noted") }
                    Button("☕️ I took a break") { store.log(.breakTaken); confirm("Enjoy the break") }
                    Button("☀️ I just woke up") { store.log(.wokeUp); confirm("Good morning!") }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            // Fixed-height slot so the panel doesn't jump when the message appears.
            Text(confirmation ?? " ")
                .font(.caption)
                .foregroundStyle(.green)
                .animation(.easeInOut(duration: 0.2), value: confirmation)
        }
        .controlSize(.small)
    }

    private func confirm(_ message: String) {
        ticker.refresh()
        confirmationID += 1
        let id = confirmationID
        confirmation = "✓ " + message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            // Only clear if no newer tap replaced the message meanwhile.
            if confirmationID == id { confirmation = nil }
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
