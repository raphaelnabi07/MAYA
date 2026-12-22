import CoreLocation
import Foundation
import UserNotifications

enum LocationReminderError: LocalizedError {
    case notificationDenied
    case addressNotFound(String)

    var errorDescription: String? {
        switch self {
        case .notificationDenied:
            return "Autorisation de notifications refusée pour programmer un rappel géolocalisé."
        case .addressNotFound(let query):
            return "Adresse introuvable pour « \(query) ». Ajoute ce lieu dans Réglages → Lieux favoris."
        }
    }
}

@MainActor
protocol LocationReminderProviding: AnyObject {
    func scheduleLocationReminder(
        title: String,
        placeName: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double,
        onExit: Bool
    ) async throws -> String

    func geocodeAddress(_ query: String) async throws -> (latitude: Double, longitude: Double, formatted: String)
}

@MainActor
final class LocationReminderService: LocationReminderProviding {
    private let center = UNUserNotificationCenter.current()
    private let locationManager = CLLocationManager()

    func scheduleLocationReminder(
        title: String,
        placeName: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double = 150,
        onExit: Bool
    ) async throws -> String {
        let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        guard granted else {
            throw LocationReminderError.notificationDenied
        }

        // Request Always authorization if needed for background geofencing (best-effort)
        if locationManager.authorizationStatus == .notDetermined || locationManager.authorizationStatus == .authorizedWhenInUse {
            locationManager.requestAlwaysAuthorization()
        }

        let clampedRadius = max(50, min(1000, radiusMeters))
        let region = CLCircularRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            radius: clampedRadius,
            identifier: "maya.geofence.\(UUID().uuidString)"
        )
        region.notifyOnEntry = !onExit
        region.notifyOnExit = onExit

        let content = UNMutableNotificationContent()
        content.title = onExit ? "En quittant \(placeName)" : "En arrivant à \(placeName)"
        content.body = title
        content.sound = .default

        let trigger = UNLocationNotificationTrigger(region: region, repeats: false)
        let request = UNNotificationRequest(
            identifier: "maya.locrem.\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )
        try await center.add(request)

        let verb = onExit ? "en quittant" : "en arrivant à"
        return "Rappel géolocalisé créé : « \(title) » \(verb) \(placeName)."
    }

    func geocodeAddress(_ query: String) async throws -> (latitude: Double, longitude: Double, formatted: String) {
        let geocoder = CLGeocoder()
        let placemarks = try await geocoder.geocodeAddressString(query)
        guard let first = placemarks.first, let loc = first.location else {
            throw LocationReminderError.addressNotFound(query)
        }
        let parts = [first.thoroughfare, first.locality, first.country].compactMap { $0 }
        let formatted = parts.isEmpty ? query : parts.joined(separator: ", ")
        return (loc.coordinate.latitude, loc.coordinate.longitude, formatted)
    }
}
