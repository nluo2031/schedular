import SwiftUI
import PetCore

/// Compact task form. Enter in any field submits.
/// `AddTaskForm()` adds a new task; `AddTaskForm(editing: task, onDone:)` edits that task's
/// fields in place (never its sessions or override) and calls `onDone` on save or cancel.
struct AddTaskForm: View {
    @Environment(Store.self) private var store

    private var editing: PetTask?
    private var onDone: (() -> Void)?

    @State private var title = ""
    @State private var guess = ""
    @State private var tags = ""
    @State private var difficulty: Difficulty = .hard
    @State private var isRecurring = false
    @State private var hasDue = false
    @State private var due = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var hint: String?

    init() {}

    init(editing task: PetTask, onDone: @escaping () -> Void) {
        editing = task
        self.onDone = onDone
        _title = State(initialValue: task.title)
        _guess = State(initialValue: Fmt.duration(task.guessMinutes))
        _tags = State(initialValue: task.tags.joined(separator: ", "))
        _difficulty = State(initialValue: task.difficulty)
        _isRecurring = State(initialValue: task.isRecurring)
        _hasDue = State(initialValue: task.due != nil)
        if let d = task.due { _due = State(initialValue: d) }
    }

    private var parsedGuess: Double? { Fmt.parseMinutes(guess) }
    private var canSubmit: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && parsedGuess != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if editing == nil {
                Text("Add task").font(.caption).foregroundStyle(.secondary)
            }
            TextField("Title", text: $title)
            HStack(spacing: 6) {
                TextField("Guess (45, 1h30)", text: $guess)
                    .frame(width: 110)
                TextField("Tags (pset, 15-122)", text: $tags)
            }
            HStack(spacing: 8) {
                Picker("", selection: $difficulty) {
                    Text("Hard").tag(Difficulty.hard)
                    Text("Easy").tag(Difficulty.easy)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Toggle("Recurring", isOn: $isRecurring)
                Spacer()
            }
            HStack(spacing: 8) {
                Toggle("Due", isOn: $hasDue)
                if hasDue {
                    DatePicker("", selection: $due, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.compact)
                }
                Spacer()
                if let onDone { Button("Cancel", action: onDone) }
                Button(editing == nil ? "Add" : "Save", action: submit)
                    // Only the add form claims Return-as-default; the edit form submits via onSubmit.
                    .keyboardShortcut(editing == nil ? .defaultAction : nil)
                    .disabled(!canSubmit)
            }
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.small)
        // .onSubmit applies to every TextField inside this view, so Enter works in any of them.
        .onSubmit(submit)
    }

    private func submit() {
        let cleanTitle = title.trimmingCharacters(in: .whitespaces)
        guard !cleanTitle.isEmpty else { hint = "Give it a name first."; return }
        guard let minutes = parsedGuess else {
            hint = "Add a rough guess — like 45, 90 or 1h30."
            return
        }
        if let task = editing {
            // The field shows a rounded guess; keep the exact old value if it wasn't touched.
            let kept = guess == Fmt.duration(task.guessMinutes) ? task.guessMinutes : minutes
            store.updateTask(taskID: task.id, title: cleanTitle, guessMinutes: kept,
                             tags: Fmt.parseTags(tags), difficulty: difficulty,
                             due: hasDue ? due : nil, isRecurring: isRecurring)
            onDone?()
            return
        }
        store.addTask(title: cleanTitle, guessMinutes: minutes, tags: Fmt.parseTags(tags),
                      difficulty: difficulty, due: hasDue ? due : nil, isRecurring: isRecurring)
        title = ""; guess = ""; tags = ""
        isRecurring = false; hasDue = false
        hint = "Added ✓"
    }
}
