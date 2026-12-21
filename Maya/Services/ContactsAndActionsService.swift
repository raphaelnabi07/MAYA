import Contacts
import Foundation
import UIKit

struct ContactMatchDTO: Sendable, Equatable {
    let fullName: String
    let phoneNumbers: [String]
    let emails: [String]
}

struct DeviceStatusSnapshot: Sendable, Equatable {
    let batteryPercent: Int?
    let batteryStateDescription: String
    let localDateTimeFormatted: String
    let audioRoute: String
}

enum ContactsServiceError: LocalizedError {
    case permissionDenied

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "L'accès aux Contacts est refusé. Autorise Maya dans Réglages iOS."
        }
    }
}

@MainActor
protocol ContactsAndActionsProviding: AnyObject {
    func searchContacts(query: String) async throws -> [ContactMatchDTO]
    func openPhoneCall(phoneNumber: String) async -> Bool
    func openSMS(phoneNumber: String, messageBody: String?) async -> Bool
    func openMapsDirections(destination: String) async -> Bool
    func getDeviceStatus(audioRoute: String) -> DeviceStatusSnapshot
}

@MainActor
final class ContactsAndActionsService: ContactsAndActionsProviding {
    private let contactStore = CNContactStore()

    func searchContacts(query: String) async throws -> [ContactMatchDTO] {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            let granted = try await requestContactsAccess()
            guard granted else { throw ContactsServiceError.permissionDenied }
        } else if status != .authorized {
            throw ContactsServiceError.permissionDenied
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: trimmed)
        let contacts = try contactStore.unifiedContacts(matching: predicate, keysToFetch: keys)

        return contacts.prefix(8).map { contact in
            let fullName = [contact.givenName, contact.familyName]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let phones = contact.phoneNumbers.map { $0.value.stringValue }
            let emails = contact.emailAddresses.map { $0.value as String }
            return ContactMatchDTO(
                fullName: fullName.isEmpty ? "Contact" : fullName,
                phoneNumbers: phones,
                emails: emails
            )
        }
    }

    func openPhoneCall(phoneNumber: String) async -> Bool {
        let cleaned = phoneNumber.filter { $0.isNumber || $0 == "+" }
        guard !cleaned.isEmpty, let url = URL(string: "tel://\(cleaned)") else { return false }
        return await UIApplication.shared.open(url)
    }

    func openSMS(phoneNumber: String, messageBody: String?) async -> Bool {
        let cleaned = phoneNumber.filter { $0.isNumber || $0 == "+" }
        guard !cleaned.isEmpty else { return false }
        var components = URLComponents()
        components.scheme = "sms"
        components.path = cleaned
        if let body = messageBody, !body.isEmpty {
            components.queryItems = [URLQueryItem(name: "body", value: body)]
        }
        guard let url = components.url else { return false }
        return await UIApplication.shared.open(url)
    }

    func openMapsDirections(destination: String) async -> Bool {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var components = URLComponents(string: "maps://")
        components?.queryItems = [URLQueryItem(name: "daddr", value: trimmed)]
        guard let url = components?.url else { return false }
        return await UIApplication.shared.open(url)
    }

    func getDeviceStatus(audioRoute: String) -> DeviceStatusSnapshot {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let percent = level >= 0 ? Int(round(level * 100)) : nil

        let stateDesc: String
        switch UIDevice.current.batteryState {
        case .charging: stateDesc = "en charge"
        case .full: stateDesc = "chargée à 100 %"
        case .unplugged: stateDesc = "sur batterie"
        default: stateDesc = "état inconnu"
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateStyle = .full
        df.timeStyle = .short

        return DeviceStatusSnapshot(
            batteryPercent: percent,
            batteryStateDescription: stateDesc,
            localDateTimeFormatted: df.string(from: Date()),
            audioRoute: audioRoute
        )
    }

    private nonisolated func requestContactsAccess() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            CNContactStore().requestAccess(for: .contacts) { granted, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: granted)
                }
            }
        }
    }
}
