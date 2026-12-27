import Foundation
import SwiftUI

struct EventCreationTargets: Equatable {
    let choices: [AgendaCalendarChoice]
    let preferredID: String?

    static func select(choices: [AgendaCalendarChoice], selectedIDs: Set<String>,
                       systemDefaultID: String?) -> Self {
        let ids = Set(choices.map(\.calendarIdentifier))
        let visible = choices.filter { selectedIDs.contains($0.calendarIdentifier) }
        let defaultID = systemDefaultID.flatMap { ids.contains($0) ? $0 : nil }
        // Prefer a selected writable calendar; the actual target is always
        // visible in the picker before Save. Do not select calendars silently.
        let preferred: String?
        if let defaultID, selectedIDs.contains(defaultID) { preferred = defaultID }
        else if visible.count == 1 { preferred = visible[0].calendarIdentifier }
        else { preferred = defaultID ?? visible.first?.calendarIdentifier ?? choices.first?.calendarIdentifier }
        return Self(choices: choices, preferredID: preferred)
    }
}

struct EventCreationInput: Equatable {
    let title: String
    let calendarID: String
    let start: Date
    let end: Date
    let allDay: Bool

    var isValid: Bool {
        !title.isEmpty && title.count <= 500 && title == title.trimmingCharacters(in: .whitespacesAndNewlines) &&
            !calendarID.isEmpty && end > start
    }

    static func make(title: String, calendarID: String, start: Date, allDay: Bool, durationMinutes: Int,
                     calendar: Calendar = .current) -> Self? {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let actualStart = allDay ? calendar.startOfDay(for: start) : start
        let actualEnd: Date?
        if allDay { actualEnd = calendar.date(byAdding: .day, value: 1, to: actualStart) }
        else if (5...1440).contains(durationMinutes) { actualEnd = calendar.date(byAdding: .minute, value: durationMinutes, to: actualStart) }
        else { return nil }
        guard let actualEnd else { return nil }
        let result = Self(title: cleaned, calendarID: calendarID, start: actualStart, end: actualEnd, allDay: allDay)
        return result.isValid ? result : nil
    }
}

enum EventCreationResult: Equatable {
    case created, permissionDenied, calendarUnavailable, invalidInput, saveFailed, busy

    var errorMessage: String? {
        switch self {
        case .created: return nil
        case .permissionDenied: return "Calendar access is not allowed. Check Hairline Settings."
        case .calendarUnavailable: return "This calendar is no longer writable. Choose a different calendar."
        case .invalidInput: return "Enter a title, choose a calendar and set a valid time."
        case .saveFailed: return "Could not save this event. Please try again."
        case .busy: return "An event is being saved. Please wait."
        }
    }
}

@MainActor
final class EventComposerModel: ObservableObject {
    @Published var title = ""
    @Published var start: Date
    @Published var allDay = false
    @Published var durationMinutes = 60
    @Published var calendarID: String
    @Published private(set) var choices: [AgendaCalendarChoice]
    @Published private(set) var isSaving = false
    @Published private(set) var saved = false
    @Published private(set) var error: String?
    private let store: CalendarStore
    var onSaved: (() -> Void)?

    init(store: CalendarStore, selectedDate: Date) {
        self.store = store
        let calendar = Calendar.current
        let date = calendar.startOfDay(for: selectedDate)
        start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        let targets = store.eventCreationTargets()
        choices = targets.choices
        calendarID = targets.preferredID ?? ""
    }

    var input: EventCreationInput? {
        guard choices.contains(where: { $0.calendarIdentifier == calendarID }) else { return nil }
        return EventCreationInput.make(title: title, calendarID: calendarID, start: start, allDay: allDay, durationMinutes: durationMinutes)
    }
    var canSave: Bool { input != nil && !isSaving && !saved }
    var destinationVisible: Bool { store.selectedIDs.contains(calendarID) }
    var hasPermission: Bool { store.permission == .authorized }

    func reloadCalendars() {
        let targets = store.eventCreationTargets()
        choices = targets.choices
        if !choices.contains(where: { $0.calendarIdentifier == calendarID }) {
            calendarID = targets.preferredID ?? ""
        }
    }

    func submit() {
        guard !isSaving && !saved else { return }
        guard let input else { error = EventCreationResult.invalidInput.errorMessage; return }
        isSaving = true
        error = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            await Task.yield()
            let result = await self.store.createEvent(input)
            self.isSaving = false
            if result == .created {
                self.saved = true
                self.onSaved?()
            } else {
                self.error = result.errorMessage
                if result == .calendarUnavailable { self.reloadCalendars() }
            }
        }
    }
}

struct EventComposerView: View {
    @ObservedObject var model: EventComposerModel
    let close: () -> Void
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Add Event").font(.title2.weight(.semibold))
            TextField("Event title", text: $model.title)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .accessibilityLabel("Event title")
            if model.choices.isEmpty {
                Text(model.hasPermission ? "No writable calendars found. Add or enable one in Calendar." : "Calendar access is not allowed.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Check calendars again") { model.reloadCalendars() }
            } else {
                Picker("Calendar", selection: $model.calendarID) {
                    ForEach(model.choices, id: \.calendarIdentifier) { item in
                        Text(item.title).tag(item.calendarIdentifier)
                    }
                }
                if !model.destinationVisible {
                    Text("This calendar is not selected in Hairline. Choose it in Calendar Events to see the new event here.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("All day", isOn: $model.allDay)
            DatePicker(model.allDay ? "Date" : "Starts", selection: $model.start,
                       displayedComponents: model.allDay ? [.date] : [.date, .hourAndMinute])
            if !model.allDay {
                Picker("Duration", selection: $model.durationMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("90 minutes").tag(90)
                    Text("2 hours").tag(120)
                }
            }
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
        .frame(width: 440, height: 340)
        .disabled(model.saved)
        .onAppear { titleFocused = true }
    }
}
