import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

struct FitbitHealthSummary: Sendable, Equatable {
    let date: String
    let steps: Int?
    let distanceKm: Double?
    let caloriesBurned: Int?
    let activeMinutes: Int?
    let restingHeartRate: Int?
    let sleepTotalMinutes: Int?
    let sleepDeepMinutes: Int?
    let sleepLightMinutes: Int?
    let sleepRemMinutes: Int?

    var formattedSummary: String {
        var parts: [String] = ["Données Fitbit pour \(date) :"]
        if let steps { parts.append("Pas : \(steps)") }
        if let distanceKm { parts.append(String(format: "Distance : %.2f km", distanceKm)) }
        if let caloriesBurned { parts.append("Calories brûlées : \(caloriesBurned) kcal") }
        if let activeMinutes { parts.append("Minutes actives : \(activeMinutes) min") }
        if let restingHeartRate { parts.append("Fréquence cardiaque au repos : \(restingHeartRate) bpm") }
        if let sleepTotalMinutes {
            let h = sleepTotalMinutes / 60
            let m = sleepTotalMinutes % 60
            var sleepStr = "Sommeil : \(h) h \(String(format: "%02d", m))"
            var details: [String] = []
            if let deep = sleepDeepMinutes { details.append("profond \(deep) min") }
            if let rem = sleepRemMinutes { details.append("paradoxal \(rem) min") }
            if let light = sleepLightMinutes { details.append("léger \(light) min") }
            if !details.isEmpty {
                sleepStr += " (\(details.joined(separator: ", ")))"
            }
            parts.append(sleepStr)
        }
        if parts.count == 1 {
            return "Aucune donnée Fitbit enregistrée pour \(date)."
        }
        return parts.joined(separator: " | ")
    }
}

struct FitbitPKCE: Sendable {
    let codeVerifier: String
    let codeChallenge: String

    init(verifier: String? = nil) {
        let v: String
        if let verifier {
            v = verifier
        } else {
            var bytes = [UInt8](repeating: 0, count: 32)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            v = Self.base64URLEncode(Data(bytes))
        }
        self.codeVerifier = v
        let digest = SHA256.hash(data: Data(v.utf8))
        self.codeChallenge = Self.base64URLEncode(Data(digest))
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum FitbitError: LocalizedError, Equatable {
    case missingClientID
    case notConnected
    case authCancelled
    case tokenExchangeFailed
    case apiError(Int)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Saisis d'abord ton Client ID Fitbit (dev.fitbit.com) dans les Réglages."
        case .notConnected:
            return "Ton compte Google Fitbit n'est pas encore connecté. Connecte-le dans Maya → Réglages → Google Fitbit."
        case .authCancelled:
            return "Connexion Fitbit annulée."
        case .tokenExchangeFailed:
            return "Impossible d'obtenir le jeton d'accès Fitbit. Vérifie ton Client ID et l'URL de redirection maya://fitbit-auth."
        case .apiError(let code):
            return "Erreur API Fitbit (HTTP \(code))."
        }
    }
}

@MainActor
protocol FitbitProviding: AnyObject {
    var isConnected: Bool { get }
    func connect(clientID: String) async throws
    func disconnect()
    func fetchHealthSummary(date: String, clientID: String) async throws -> FitbitHealthSummary
}

@MainActor
final class FitbitService: NSObject, FitbitProviding {
    static let redirectURI = "maya://fitbit-auth"
    static let callbackScheme = "maya"

    private let keychain: KeychainStoring
    private let session: URLSession
    private var authSession: ASWebAuthenticationSession?

    init(keychain: KeychainStoring = KeychainService.shared, session: URLSession = .shared) {
        self.keychain = keychain
        self.session = session
        super.init()
    }

    var isConnected: Bool {
        keychain.load(.fitbitAccessToken) != nil
    }

    func disconnect() {
        try? keychain.delete(.fitbitAccessToken)
        try? keychain.delete(.fitbitRefreshToken)
    }

    func connect(clientID: String) async throws {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw FitbitError.missingClientID }

        let pkce = FitbitPKCE()
        var components = URLComponents(string: "https://www.fitbit.com/oauth2/authorize")
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: trimmedID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: "activity heartrate sleep profile"),
            URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]

        guard let authURL = components?.url else {
            throw FitbitError.tokenExchangeFailed
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let webAuth = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: Self.callbackScheme
            ) { url, error in
                if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(throwing: FitbitError.authCancelled)
                }
            }
            webAuth.presentationContextProvider = self
            webAuth.prefersEphemeralWebBrowserSession = false
            self.authSession = webAuth
            webAuth.start()
        }
        self.authSession = nil

        let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems
        guard let code = queryItems?.first(where: { $0.name == "code" })?.value else {
            throw FitbitError.tokenExchangeFailed
        }

        try await exchangeCodeForToken(code: code, clientID: trimmedID, verifier: pkce.codeVerifier)
    }

    func fetchHealthSummary(date: String = "today", clientID: String) async throws -> FitbitHealthSummary {
        guard let accessToken = keychain.load(.fitbitAccessToken) else {
            throw FitbitError.notConnected
        }

        let normalizedDate = Self.normalizeDateArgument(date)
        let effectiveToken: String
        do {
            let activityData = try await authorizedGET(
                urlString: "https://api.fitbit.com/1/user/-/activities/date/\(normalizedDate).json",
                accessToken: accessToken,
                clientID: clientID
            )
            effectiveToken = keychain.load(.fitbitAccessToken) ?? accessToken

            let heartData = try? await authorizedGET(
                urlString: "https://api.fitbit.com/1/user/-/activities/heart/date/\(normalizedDate)/1d.json",
                accessToken: effectiveToken,
                clientID: clientID
            )
            let sleepData = try? await authorizedGET(
                urlString: "https://api.fitbit.com/1.2/user/-/sleep/date/\(normalizedDate).json",
                accessToken: effectiveToken,
                clientID: clientID
            )

            return Self.parseHealthSummary(
                date: normalizedDate,
                activityJSON: activityData,
                heartJSON: heartData,
                sleepJSON: sleepData
            )
        } catch {
            throw error
        }
    }

    // MARK: - Token Exchange & Auto Refresh

    private func exchangeCodeForToken(code: String, clientID: String, verifier: String) async throws {
        guard let url = URL(string: "https://api.fitbit.com/oauth2/token") else {
            throw FitbitError.tokenExchangeFailed
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyComps = URLComponents()
        bodyComps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        request.httpBody = bodyComps.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw FitbitError.tokenExchangeFailed
        }

        try persistTokenResponse(data)
    }

    private func refreshAccessToken(clientID: String) async throws -> String {
        guard let refreshToken = keychain.load(.fitbitRefreshToken),
              !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = URL(string: "https://api.fitbit.com/oauth2/token") else {
            throw FitbitError.notConnected
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyComps = URLComponents()
        bodyComps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken)
        ]
        request.httpBody = bodyComps.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            disconnect()
            throw FitbitError.notConnected
        }

        return try persistTokenResponse(data)
    }

    @discardableResult
    private func persistTokenResponse(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String else {
            throw FitbitError.tokenExchangeFailed
        }
        try keychain.save(accessToken, for: .fitbitAccessToken)
        if let refreshToken = json["refresh_token"] as? String {
            try keychain.save(refreshToken, for: .fitbitRefreshToken)
        }
        return accessToken
    }

    private func performGET(url: URL, token: String) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func authorizedGET(urlString: String, accessToken: String, clientID: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw FitbitError.apiError(0) }

        let (data, status) = try await performGET(url: url, token: accessToken)
        if status == 401 {
            let refreshed = try await refreshAccessToken(clientID: clientID)
            let (retryData, retryStatus) = try await performGET(url: url, token: refreshed)
            guard (200..<300).contains(retryStatus) else {
                throw FitbitError.apiError(retryStatus)
            }
            return retryData
        }

        guard (200..<300).contains(status) else {
            throw FitbitError.apiError(status)
        }
        return data
    }

    // MARK: - Pure Parsers (unit-testable)

    static func normalizeDateArgument(_ raw: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "today" || lower == "aujourd'hui" {
            return "today"
        }
        if lower == "yesterday" || lower == "hier" {
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd"
            return df.string(from: yesterday)
        }
        return lower
    }

    static func parseHealthSummary(
        date: String,
        activityJSON: Data?,
        heartJSON: Data?,
        sleepJSON: Data?
    ) -> FitbitHealthSummary {
        var steps: Int?
        var distanceKm: Double?
        var calories: Int?
        var activeMinutes: Int?
        var restingHR: Int?
        var sleepTotal: Int?
        var sleepDeep: Int?
        var sleepLight: Int?
        var sleepRem: Int?

        if let activityJSON,
           let obj = try? JSONSerialization.jsonObject(with: activityJSON) as? [String: Any],
           let summary = obj["summary"] as? [String: Any] {
            steps = summary["steps"] as? Int
            calories = summary["caloriesOut"] as? Int
            let fairly = summary["fairlyActiveMinutes"] as? Int ?? 0
            let very = summary["veryActiveMinutes"] as? Int ?? 0
            if summary["fairlyActiveMinutes"] != nil || summary["veryActiveMinutes"] != nil {
                activeMinutes = fairly + very
            }
            if let distances = summary["distances"] as? [[String: Any]],
               let totalEntry = distances.first(where: { ($0["activity"] as? String) == "total" }),
               let dist = totalEntry["distance"] as? Double {
                distanceKm = dist
            }
        }

        if let heartJSON,
           let obj = try? JSONSerialization.jsonObject(with: heartJSON) as? [String: Any],
           let list = obj["activities-heart"] as? [[String: Any]],
           let first = list.first,
           let value = first["value"] as? [String: Any] {
            restingHR = value["restingHeartRate"] as? Int
        }

        if let sleepJSON,
           let obj = try? JSONSerialization.jsonObject(with: sleepJSON) as? [String: Any],
           let summary = obj["summary"] as? [String: Any] {
            sleepTotal = summary["totalMinutesAsleep"] as? Int
            if let stages = summary["stages"] as? [String: Any] {
                sleepDeep = stages["deep"] as? Int
                sleepLight = stages["light"] as? Int
                sleepRem = stages["rem"] as? Int
            }
        }

        return FitbitHealthSummary(
            date: date,
            steps: steps,
            distanceKm: distanceKm,
            caloriesBurned: calories,
            activeMinutes: activeMinutes,
            restingHeartRate: restingHR,
            sleepTotalMinutes: sleepTotal,
            sleepDeepMinutes: sleepDeep,
            sleepLightMinutes: sleepLight,
            sleepRemMinutes: sleepRem
        )
    }
}

extension FitbitService: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }
}
