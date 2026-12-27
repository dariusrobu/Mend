import Foundation
import SwiftUI

struct ReminderCreationInput: Equatable {
    let title: String
    let due: DateComponents?

    var isValid: Bool {
        !title.isEmpty && title.count <= 500 && title == title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func make(title: String, date: Date, includeDate: Bool, includeTime: Bool,
                     localCalendar: Calendar = .current) -> Self? {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 500 else { return nil }
        guard includeDate else { return Self(title: cleaned, due: nil) }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = localCalendar.timeZone
        let fields: Set<Calendar.Component> = includeTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
        var due = gregorian.dateComponents(fields, from: date)
        due.calendar = gregorian
        // Date-only reminders are floating local days. Timed reminders carry
        // the selected local timezone so EventKit preserves the due instant.
        due.timeZone = includeTime ? gregorian.timeZone : nil
        return Self(title: cleaned, due: due)
    }
}

@MainActor
final class ReminderComposerModel: ObservableObject {
    @Published var title = ""
    @Published var date: Date
    @Published var includeDate = true
    @Published var includeTime = false
    @Published private(set) var isSaving = false
    @Published private(set) var saved = false
    @Published private(set) var error: String?
    private let store: ReminderStore
    var onSaved: (() -> Void)?

    init(store: ReminderStore, selectedDate: Date) {
        self.store = store
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: selectedDate)
        date = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    var input: ReminderCreationInput? {
        ReminderCreationInput.make(title: title, date: date, includeDate: includeDate, includeTime: includeTime)
    }
    var canSave: Bool { input != nil && !isSaving && !saved }

    func submit() {
        guard !isSaving && !saved else { return }
        guard let input else { error = ReminderCreationResult.invalidTitle.errorMessage; return }
        isSaving = true
        error = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            await Task.yield()
            let result = await self.store.createReminder(input)
            self.isSaving = false
            if result == .created {
                self.saved = true
                self.onSaved?()
            } else {
                self.error = result.errorMessage
            }
        }
    }
}

struct ReminderComposerView: View {
    @ObservedObject var model: ReminderComposerModel
    let close: () -> Void
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Add Reminder").font(.title2.weight(.semibold))
            TextField("Reminder title", text: $model.title)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .accessibilityLabel("Reminder title")
            Toggle("Due date", isOn: $model.includeDate)
            if model.includeDate {
                DatePicker("Date", selection: $model.date, displayedComponents: .date)
                Toggle("Include time", isOn: $model.includeTime)
                if model.includeTime {
                    DatePicker("Time", selection: $model.date, displayedComponents: .hourAndMinute)
                }
            } else {
                Text("Undated reminders appear in Hairline only when No Date is enabled.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Saves to your default list in Apple Reminders.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red)
            }
            Spacer(minLength: 0)
            HStack {
                if model.isSaving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(model.isSaving)
                Button("Save") { model.submit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canSave)
            }
        }
        .padding(22)
        .frame(width: 410, height: 325)
        .disabled(model.saved)
        .onAppear { titleFocused = true }
    }
}
