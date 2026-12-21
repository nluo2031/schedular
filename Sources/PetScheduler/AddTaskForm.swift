import SwiftUI
import PetCore

/// Compact "add a task" form. Enter in any field submits.
struct AddTaskForm: View {
    @Environment(Store.self) private var store

    @State private var title = ""
    @State private var guess = ""
    @State private var tags = ""
    @State private var difficulty: Difficulty = .hard
    @State private var isRecurring = false
    @State private var hasDue = false
    @State private var due = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var hint: String?

    private var parsedGuess: Double? { Fmt.parseMinutes(guess) }
    private var canSubmit: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && parsedGuess != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Add task").font(.caption).foregroundStyle(.secondary)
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
                Button("Add", action: submit)
                    .keyboardShortcut(.defaultAction)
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
        store.addTask(title: cleanTitle, guessMinutes: minutes, tags: Fmt.parseTags(tags),
                      difficulty: difficulty, due: hasDue ? due : nil, isRecurring: isRecurring)
        title = ""; guess = ""; tags = ""
        isRecurring = false; hasDue = false
        hint = "Added ✓"
    }
}
