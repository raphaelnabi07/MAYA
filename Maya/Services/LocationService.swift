import CoreLocation
import Foundation

struct UserLocationSnapshot: Sendable, Equatable {
    let latitude: Double
    let longitude: Double
    let city: String?
    let postalCode: String?
    let street: String?
    let country: String?

    var formattedAddress: String {
        let parts = [street, postalCode, city, country].compactMap { value -> String? in
            guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            return v
        }
        if parts.isEmpty {
            return String(format: "%.5f, %.5f", latitude, longitude)
        }
        return parts.joined(separator: ", ")
    }
}

enum LocationServiceError: LocalizedError {
    case permissionDenied
    case locationUnavailable

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "L'accès à la localisation est refusé. Autorise Maya dans Réglages iOS."
        case .locationUnavailable:
            return "Impossible d'obtenir ta position GPS pour le moment."
        }
    }
}

@MainActor
protocol LocationProviding: AnyObject {
    func fetchCurrentLocation() async throws -> UserLocationSnapshot
}

@MainActor
final class LocationService: NSObject, LocationProviding {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()

    private var authContinuation: CheckedContinuation<CLAuthorizationStatus, Never>?
    private var locationContinuation: CheckedContinuation<CLLocation, Error>?
    private var timeoutTask: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func fetchCurrentLocation() async throws -> UserLocationSnapshot {
        var status = manager.authorizationStatus
        if status == .notDetermined {
            status = await requestAuthorization()
        }

        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            throw LocationServiceError.permissionDenied
        }

        let location = try await requestOneLocation()
        let placemark = try? await geocoder.reverseGeocodeLocation(location).first

        let streetParts = [placemark?.subThoroughfare, placemark?.thoroughfare].compactMap { $0 }
        let street = streetParts.isEmpty ? nil : streetParts.joined(separator: " ")

        return UserLocationSnapshot(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            city: placemark?.locality ?? placemark?.administrativeArea,
            postalCode: placemark?.postalCode,
            street: street,
            country: placemark?.country
        )
    }

    private func requestAuthorization() async -> CLAuthorizationStatus {
        await withCheckedContinuation { continuation in
            self.authContinuation = continuation
            self.manager.requestWhenInUseAuthorization()
        }
    }

    private func requestOneLocation() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { continuation in
            self.locationContinuation = continuation
            self.timeoutTask?.cancel()
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.finishLocation(with: .failure(LocationServiceError.locationUnavailable))
            }
            self.manager.requestLocation()
        }
    }

    private func finishLocation(with result: Result<CLLocation, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let cont = locationContinuation else { return }
        locationContinuation = nil
        cont.resume(with: result)
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self, status != .notDetermined else { return }
            let cont = self.authContinuation
            self.authContinuation = nil
            cont?.resume(returning: status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let first = locations.first else { return }
        Task { @MainActor [weak self] in
            self?.finishLocation(with: .success(first))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finishLocation(with: .failure(error))
        }
    }
}
