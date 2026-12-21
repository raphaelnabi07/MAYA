import Foundation
import UIKit
import UserNotifications

enum AlarmTimerError: LocalizedError {
    case notificationPermissionDenied
    case invalidTime

    var errorDescription: String? {
        switch self {
        case .notificationPermissionDenied:
            return "Les notifications sont désactivées pour Maya. Autorise-les dans Réglages iOS pour les minuteurs et alertes."
        case .invalidTime:
            return "Heure ou durée invalide."
        }
    }
}

@MainActor
protocol AlarmTimerProviding: AnyObject {
    func scheduleTimer(seconds: Int, label: String) async throws -> Date
    func scheduleLocalAlarm(hour: Int, minute: Int, label: String) async throws -> Date
    func listPendingAlerts() async -> [String]
    func cancelAllAlerts() async
    func runAppleShortcut(name: String, inputText: String?) async -> Bool
}

@MainActor
final class AlarmAndTimerService: AlarmTimerProviding {
    private let center = UNUserNotificationCenter.current()

    func scheduleTimer(seconds: Int, label: String) async throws -> Date {
        guard seconds >= 5 else { throw AlarmTimerError.invalidTime }
        let granted = try await requestNotificationAccess()
        guard granted else { throw AlarmTimerError.notificationPermissionDenied }

        let content = UNMutableNotificationContent()
        content.title = "Maya — Minuteur terminé"
        content.body = label.isEmpty ? "Ton minuteur est terminé." : label
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
        let id = "maya.timer.\(UUID().uuidString)"
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try await center.add(request)

        return Date().addingTimeInterval(TimeInterval(seconds))
    }

    func scheduleLocalAlarm(hour: Int, minute: Int, label: String) async throws -> Date {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw AlarmTimerError.invalidTime
        }
        let granted = try await requestNotificationAccess()
        guard granted else { throw AlarmTimerError.notificationPermissionDenied }

        let now = Date()
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: now)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0

        guard var targetDate = Calendar.current.date(from: comps) else {
            throw AlarmTimerError.invalidTime
        }
        if targetDate <= now {
            targetDate = Calendar.current.date(byAdding: .day, value: 1, to: targetDate) ?? targetDate
        }

        let fireComps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: targetDate)
        let content = UNMutableNotificationContent()
        content.title = "Maya — Alerte \(String(format: "%02d:%02d", hour, minute))"
        content.body = label.isEmpty ? "Il est \(String(format: "%02d:%02d", hour, minute))." : label
        content.sound = .default

        let trigger = UNCalendarNotificationTrigger(dateMatching: fireComps, repeats: false)
        let id = "maya.alarm.\(UUID().uuidString)"
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try await center.add(request)

        return targetDate
    }

    func listPendingAlerts() async -> [String] {
        let pending = await center.pendingNotificationRequests()
        return pending.map { req in
            "\(req.content.title) : \(req.content.body)"
        }
    }

    func cancelAllAlerts() async {
        center.removeAllPendingNotificationRequests()
    }

    func runAppleShortcut(name: String, inputText: String?) async -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return false }

        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        var items = [URLQueryItem(name: "name", value: trimmedName)]
        if let inputText, !inputText.isEmpty {
            items.append(URLQueryItem(name: "input", value: "text"))
            items.append(URLQueryItem(name: "text", value: inputText))
        }
        components.queryItems = items

        guard let url = components.url else { return false }
        return await UIApplication.shared.open(url)
    }

    private func requestNotificationAccess() async throws -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        default:
            return false
        }
    }
}
