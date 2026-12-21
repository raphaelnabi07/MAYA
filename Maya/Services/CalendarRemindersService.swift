import EventKit
import Foundation

struct CalendarEventDTO: Sendable, Equatable {
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let location: String?
}

struct ReminderDTO: Sendable, Equatable {
    let title: String
    let dueDate: Date?
    let notes: String?
    let isCompleted: Bool
}

enum CalendarRemindersError: LocalizedError {
    case calendarAccessDenied
    case remindersAccessDenied
    case invalidDate(String)
    case noDefaultCalendar

    var errorDescription: String? {
        switch self {
        case .calendarAccessDenied:
            return "L'accès au Calendrier Apple est refusé. Autorise Maya dans Réglages iOS."
        case .remindersAccessDenied:
            return "L'accès aux Rappels Apple est refusé. Autorise Maya dans Réglages iOS."
        case .invalidDate(let raw):
            return "Format de date incompris : \(raw)."
        case .noDefaultCalendar:
            return "Aucun calendrier par défaut configuré sur l'iPhone."
        }
    }
}

@MainActor
protocol CalendarRemindersProviding: AnyObject {
    func fetchEvents(daysAhead: Int) async throws -> [CalendarEventDTO]
    func createEvent(title: String, startDate: Date, durationMinutes: Int, location: String?, notes: String?) async throws -> CalendarEventDTO
    func fetchReminders(includeCompleted: Bool) async throws -> [ReminderDTO]
    func createReminder(title: String, dueDate: Date?, notes: String?) async throws -> ReminderDTO
}

@MainActor
final class CalendarRemindersService: CalendarRemindersProviding {
    private let store = EKEventStore()

    func fetchEvents(daysAhead: Int) async throws -> [CalendarEventDTO] {
        let granted = try await requestCalendarAccess()
        guard granted else { throw CalendarRemindersError.calendarAccessDenied }

        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now)
        let clampedDays = max(1, min(daysAhead, 30))
        guard let endDate = Calendar.current.date(byAdding: .day, value: clampedDays, to: startOfDay) else {
            return []
        }

        let predicate = store.predicateForEvents(withStart: startOfDay, end: endDate, calendars: nil)
        let events = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }

        return events.map { event in
            CalendarEventDTO(
                title: event.title ?? "Sans titre",
                startDate: event.startDate,
                endDate: event.endDate,
                isAllDay: event.isAllDay,
                location: event.location
            )
        }
    }

    func createEvent(
        title: String,
        startDate: Date,
        durationMinutes: Int,
        location: String?,
        notes: String?
    ) async throws -> CalendarEventDTO {
        let granted = try await requestCalendarAccess()
        guard granted else { throw CalendarRemindersError.calendarAccessDenied }

        guard let calendar = store.defaultCalendarForNewEvents else {
            throw CalendarRemindersError.noDefaultCalendar
        }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        event.startDate = startDate
        event.endDate = startDate.addingTimeInterval(TimeInterval(max(5, durationMinutes) * 60))
        event.location = location
        event.notes = notes

        try store.save(event, span: .thisEvent)

        return CalendarEventDTO(
            title: event.title ?? title,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: false,
            location: event.location
        )
    }

    func fetchReminders(includeCompleted: Bool) async throws -> [ReminderDTO] {
        let granted = try await requestRemindersAccess()
        guard granted else { throw CalendarRemindersError.remindersAccessDenied }

        let predicate = includeCompleted
            ? store.predicateForReminders(in: nil)
            : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)

        let reminders: [EKReminder] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { items in
                continuation.resume(returning: items ?? [])
            }
        }

        return reminders
            .prefix(25)
            .map { rem in
                let due = rem.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                return ReminderDTO(
                    title: rem.title ?? "Rappel",
                    dueDate: due,
                    notes: rem.notes,
                    isCompleted: rem.isCompleted
                )
            }
    }

    func createReminder(title: String, dueDate: Date?, notes: String?) async throws -> ReminderDTO {
        let granted = try await requestRemindersAccess()
        guard granted else { throw CalendarRemindersError.remindersAccessDenied }

        let reminder = EKReminder(eventStore: store)
        reminder.calendar = store.defaultCalendarForNewReminders()
        reminder.title = title
        reminder.notes = notes

        if let dueDate {
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
            reminder.dueDateComponents = comps
            reminder.addAlarm(EKAlarm(absoluteDate: dueDate))
        }

        try store.save(reminder, commit: true)

        return ReminderDTO(
            title: title,
            dueDate: dueDate,
            notes: notes,
            isCompleted: false
        )
    }

    private func requestCalendarAccess() async throws -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .fullAccess { return true }
        return try await store.requestFullAccessToEvents()
    }

    private func requestRemindersAccess() async throws -> Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        if status == .fullAccess { return true }
        return try await store.requestFullAccessToReminders()
    }

    // MARK: - Flexible Date Parser (for LLM tool arguments)

    nonisolated static func parseFlexibleDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: trimmed) { return d }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd"
        ]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }
}
