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
        var parts: [String] = ["Données Google Health / Fitbit pour \(date) :"]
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
            return "Aucune donnée Google Health / Fitbit enregistrée pour \(date)."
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
    case invalidClientIDFormat(String)
    case notConnected
    case authCancelled
    case oauthDenied(String)
    case tokenExchangeFailed(String)
    case apiError(Int)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Saisis d'abord ton ID client OAuth iOS Google Cloud (…apps.googleusercontent.com) dans les Réglages."
        case .invalidClientIDFormat(let hint):
            return hint
        case .notConnected:
            return "Ton compte Google Health / Fitbit n'est pas encore connecté. Connecte-le dans Maya → Réglages → Google Health / Fitbit."
        case .authCancelled:
            return "Connexion Google Health annulée."
        case .oauthDenied(let detail):
            return "Google a refusé l'autorisation : \(detail)"
        case .tokenExchangeFailed(let detail):
            let suffix = detail.isEmpty
                ? "Vérifie que tu utilises bien un ID client OAuth de type iOS (Bundle ID : com.maya.assistant) et que ton compte Gmail est ajouté dans les Utilisateurs tests sur Google Cloud."
                : detail
            return "Échange de jeton Google impossible : \(suffix)"
        case .apiError(let code):
            if code == 403 {
                return "Accès Google Health API refusé (403). Active « Google Health API » dans Google Cloud Console → Bibliothèque."
            }
            return "Erreur Google Health API (HTTP \(code))."
        }
    }
}

@MainActor
protocol FitbitProviding: AnyObject {
    var isConnected: Bool { get }
    func connect(clientID: String, clientSecret: String?) async throws
    func disconnect()
    func fetchHealthSummary(date: String, clientID: String) async throws -> FitbitHealthSummary
}

extension FitbitProviding {
    func connect(clientID: String) async throws {
        try await connect(clientID: clientID, clientSecret: nil)
    }
}

/// Connects to Google Health API v4 (which replaced the retired legacy Fitbit Web API / dev.fitbit.com)
/// via native Google Cloud OAuth 2.0 + PKCE using ASWebAuthenticationSession.
@MainActor
final class FitbitService: NSObject, FitbitProviding {
    static let googleAuthorizeEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    static let googleTokenEndpoint = "https://oauth2.googleapis.com/token"
    static let googleHealthBaseURL = "https://health.googleapis.com/v4"
    static let googleHealthScopes = [
        "https://www.googleapis.com/auth/googlehealth.activity_and_fitness.readonly",
        "https://www.googleapis.com/auth/googlehealth.sleep.readonly",
        "https://www.googleapis.com/auth/googlehealth.health_metrics_and_measurements.readonly"
    ].joined(separator: " ")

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

    /// Validates a Google Cloud OAuth 2.0 Client ID (required since legacy dev.fitbit.com was retired).
    nonisolated static func validateClientID(_ raw: String) -> FitbitError? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .missingClientID }
        if trimmed.hasPrefix("AIza") || trimmed.contains("{") {
            return .invalidClientIDFormat(
                "Tu as collé une Clé API ou un JSON. Pour Google Health / Fitbit, crée un ID client OAuth 2.0 (type iOS, Bundle ID : com.maya.assistant) dans Google Cloud → Identifiants. Il finit par .apps.googleusercontent.com."
            )
        }
        guard trimmed.lowercased().hasSuffix(".apps.googleusercontent.com"), !trimmed.contains(" ") else {
            return .invalidClientIDFormat(
                "L'ancien portail dev.fitbit.com est fermé. Utilise ton ID client OAuth 2.0 Google Cloud (format : 123456-xxx.apps.googleusercontent.com, type iOS, Bundle ID : com.maya.assistant)."
            )
        }
        return nil
    }

    /// Computes Google's official iOS reversed client ID URL scheme:
    /// `12345-abc.apps.googleusercontent.com` -> `com.googleusercontent.apps.12345-abc`
    nonisolated static func reversedClientIDScheme(from clientID: String) -> String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard trimmed.lowercased().hasSuffix(suffix) else { return nil }
        let prefix = String(trimmed.dropLast(suffix.count))
        guard !prefix.isEmpty else { return nil }
        return "com.googleusercontent.apps.\(prefix)"
    }

    nonisolated static func redirectURI(for clientID: String) -> String? {
        guard let scheme = reversedClientIDScheme(from: clientID) else { return nil }
        return "\(scheme):/oauth2redirect/google"
    }

    func connect(clientID: String, clientSecret: String? = nil) async throws {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let validationError = Self.validateClientID(trimmedID) {
            throw validationError
        }

        guard let callbackScheme = Self.reversedClientIDScheme(from: trimmedID),
              let redirectURI = Self.redirectURI(for: trimmedID) else {
            throw FitbitError.invalidClientIDFormat("Format d'ID client OAuth Google invalide.")
        }

        let effectiveSecret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? keychain.load(.fitbitClientSecret)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let pkce = FitbitPKCE()
        var components = URLComponents(string: Self.googleAuthorizeEndpoint)
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: trimmedID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: Self.googleHealthScopes),
            URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent select_account")
        ]

        guard let authURL = components?.url else {
            throw FitbitError.tokenExchangeFailed("URL OAuth Google invalide.")
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let webAuth = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: callbackScheme
            ) { url, _ in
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
        if let err = queryItems?.first(where: { $0.name == "error" })?.value {
            let desc = queryItems?.first(where: { $0.name == "error_description" })?.value ?? err
            throw FitbitError.oauthDenied(desc)
        }
        guard let code = queryItems?.first(where: { $0.name == "code" })?.value else {
            throw FitbitError.tokenExchangeFailed("Aucun code d'autorisation renvoyé par Google.")
        }

        try await exchangeCodeForToken(
            code: code,
            clientID: trimmedID,
            clientSecret: effectiveSecret,
            redirectURI: redirectURI,
            verifier: pkce.codeVerifier
        )
    }

    func fetchHealthSummary(date: String = "today", clientID: String) async throws -> FitbitHealthSummary {
        guard let accessToken = keychain.load(.fitbitAccessToken) else {
            throw FitbitError.notConnected
        }

        let normalizedDate = Self.normalizeDateArgument(date)
        let (startComps, endComps, isoStart, isoEnd) = Self.civilDayRange(for: normalizedDate)

        let dailyRollUpBody: [String: Any] = [
            "range": [
                "start": ["year": startComps.year ?? 2026, "month": startComps.month ?? 1, "day": startComps.day ?? 1],
                "end": ["year": endComps.year ?? 2026, "month": endComps.month ?? 1, "day": endComps.day ?? 2]
            ],
            "windowSizeDays": 1
        ]
        let rollUpPayload = try JSONSerialization.data(withJSONObject: dailyRollUpBody)

        // Primary call (triggers token refresh if 401)
        let stepsData = try await authorizedPOST(
            urlString: "\(Self.googleHealthBaseURL)/users/me/dataTypes/steps/dataPoints:dailyRollUp",
            body: rollUpPayload,
            accessToken: accessToken,
            clientID: clientID
        )
        let effectiveToken = keychain.load(.fitbitAccessToken) ?? accessToken

        let distanceData = try? await authorizedPOST(
            urlString: "\(Self.googleHealthBaseURL)/users/me/dataTypes/distance/dataPoints:dailyRollUp",
            body: rollUpPayload,
            accessToken: effectiveToken,
            clientID: clientID
        )
        let caloriesData = try? await authorizedPOST(
            urlString: "\(Self.googleHealthBaseURL)/users/me/dataTypes/total-calories/dataPoints:dailyRollUp",
            body: rollUpPayload,
            accessToken: effectiveToken,
            clientID: clientID
        )
        let activeMinutesData = try? await authorizedPOST(
            urlString: "\(Self.googleHealthBaseURL)/users/me/dataTypes/active-minutes/dataPoints:dailyRollUp",
            body: rollUpPayload,
            accessToken: effectiveToken,
            clientID: clientID
        )
        let restingHRData = try? await authorizedPOST(
            urlString: "\(Self.googleHealthBaseURL)/users/me/dataTypes/daily-resting-heart-rate/dataPoints:dailyRollUp",
            body: rollUpPayload,
            accessToken: effectiveToken,
            clientID: clientID
        )

        let sleepPayload = try? JSONSerialization.data(withJSONObject: [
            "range": [
                "startTime": isoStart,
                "endTime": isoEnd
            ]
        ])
        let sleepData: Data?
        if let sleepPayload {
            sleepData = try? await authorizedPOST(
                urlString: "\(Self.googleHealthBaseURL)/users/me/dataTypes/sleep/dataPoints:reconcile",
                body: sleepPayload,
                accessToken: effectiveToken,
                clientID: clientID
            )
        } else {
            sleepData = nil
        }

        return Self.parseGoogleHealthV4Summary(
            date: normalizedDate,
            stepsJSON: stepsData,
            distanceJSON: distanceData,
            caloriesJSON: caloriesData,
            activeMinutesJSON: activeMinutesData,
            restingHRJSON: restingHRData,
            sleepJSON: sleepData
        )
    }

    // MARK: - Google OAuth 2.0 Token Exchange & Auto Refresh

    private func exchangeCodeForToken(
        code: String,
        clientID: String,
        clientSecret: String?,
        redirectURI: String,
        verifier: String
    ) async throws {
        guard let url = URL(string: Self.googleTokenEndpoint) else {
            throw FitbitError.tokenExchangeFailed("URL token Google invalide.")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var items: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: verifier)
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            items.append(URLQueryItem(name: "client_secret", value: secret))
        }

        var bodyComps = URLComponents()
        bodyComps.queryItems = items
        request.httpBody = bodyComps.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let serverMsg = Self.extractGoogleErrorMessage(from: data)
            throw FitbitError.tokenExchangeFailed(serverMsg.isEmpty ? "HTTP \(status)" : "HTTP \(status) — \(serverMsg)")
        }

        try persistTokenResponse(data)
    }

    private func refreshAccessToken(clientID: String) async throws -> String {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let refreshToken = keychain.load(.fitbitRefreshToken),
              !trimmedID.isEmpty,
              let url = URL(string: Self.googleTokenEndpoint) else {
            throw FitbitError.notConnected
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var items: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: trimmedID),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken)
        ]
        if let secret = keychain.load(.fitbitClientSecret)?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            items.append(URLQueryItem(name: "client_secret", value: secret))
        }

        var bodyComps = URLComponents()
        bodyComps.queryItems = items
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
            throw FitbitError.tokenExchangeFailed("Réponse JSON Google sans access_token.")
        }
        try keychain.save(accessToken, for: .fitbitAccessToken)
        if let refreshToken = json["refresh_token"] as? String {
            try keychain.save(refreshToken, for: .fitbitRefreshToken)
        }
        return accessToken
    }

    private nonisolated static func extractGoogleErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let desc = json["error_description"] as? String, !desc.isEmpty {
                return desc
            }
            if let errDict = json["error"] as? [String: Any], let msg = errDict["message"] as? String {
                return msg
            }
            if let err = json["error"] as? String {
                return err
            }
        }
        return String(data: data, encoding: .utf8)?.prefix(160).description ?? ""
    }

    private func performPOST(url: URL, body: Data, token: String) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func authorizedPOST(urlString: String, body: Data, accessToken: String, clientID: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw FitbitError.apiError(0) }

        let (data, status) = try await performPOST(url: url, body: body, token: accessToken)
        if status == 401 {
            let refreshed = try await refreshAccessToken(clientID: clientID)
            let (retryData, retryStatus) = try await performPOST(url: url, body: body, token: refreshed)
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

    // MARK: - Date Helpers & Google Health v4 Parsers (unit-testable)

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

    static func civilDayRange(for normalizedDate: String) -> (start: DateComponents, end: DateComponents, isoStart: String, isoEnd: String) {
        let cal = Calendar.current
        let targetDate: Date
        if normalizedDate == "today" {
            targetDate = Date()
        } else {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd"
            targetDate = df.date(from: normalizedDate) ?? Date()
        }
        let startOfDay = cal.startOfDay(for: targetDate)
        let nextDay = cal.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay.addingTimeInterval(86400)
        // For sleep, look back 12h before midnight so overnight sleep starting the previous evening is included.
        let sleepStart = cal.date(byAdding: .hour, value: -12, to: startOfDay) ?? startOfDay

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        return (
            cal.dateComponents([.year, .month, .day], from: startOfDay),
            cal.dateComponents([.year, .month, .day], from: nextDay),
            iso.string(from: sleepStart),
            iso.string(from: nextDay)
        )
    }

    static func parseGoogleHealthV4Summary(
        date: String,
        stepsJSON: Data?,
        distanceJSON: Data?,
        caloriesJSON: Data?,
        activeMinutesJSON: Data?,
        restingHRJSON: Data?,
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

        if let point = firstDailyRollupPoint(from: stepsJSON),
           let stepsObj = point["steps"] as? [String: Any] {
            steps = parseFlexibleInt(stepsObj["countSum"] ?? stepsObj["count"])
        }

        if let point = firstDailyRollupPoint(from: distanceJSON),
           let distObj = point["distance"] as? [String: Any] {
            if let meters = parseFlexibleDouble(distObj["metersSum"] ?? distObj["distanceMeters"]) {
                distanceKm = meters / 1000.0
            } else if let mm = parseFlexibleDouble(distObj["millimetersSum"]) {
                distanceKm = mm / 1_000_000.0
            }
        }

        if let point = firstDailyRollupPoint(from: caloriesJSON),
           let calObj = (point["totalCalories"] ?? point["calories"]) as? [String: Any],
           let kcal = parseFlexibleDouble(calObj["energyKilocalories"] ?? calObj["kilocaloriesSum"] ?? calObj["energyInKilocalories"]) {
            calories = Int(round(kcal))
        }

        if let point = firstDailyRollupPoint(from: activeMinutesJSON),
           let actObj = (point["activeMinutes"] ?? point["activeZoneMinutes"]) as? [String: Any] {
            activeMinutes = parseFlexibleInt(actObj["minutesSum"] ?? actObj["activeMinutes"] ?? actObj["totalMinutes"])
        }

        if let point = firstDailyRollupPoint(from: restingHRJSON),
           let hrObj = (point["dailyRestingHeartRate"] ?? point["restingHeartRate"]) as? [String: Any],
           let bpm = parseFlexibleDouble(hrObj["beatsPerMinute"]) {
            restingHR = Int(round(bpm))
        }

        if let sleepJSON,
           let root = try? JSONSerialization.jsonObject(with: sleepJSON) as? [String: Any] {
            let points = (root["reconciledDataPoints"] as? [[String: Any]])
                ?? (root["dataPoints"] as? [[String: Any]])
                ?? (root["sleepDataPoints"] as? [[String: Any]])
                ?? []

            var totalMin = 0
            var deepMin = 0
            var lightMin = 0
            var remMin = 0

            for pt in points {
                let sleepObj = (pt["sleep"] as? [String: Any]) ?? pt
                if let summary = sleepObj["summary"] as? [String: Any],
                   let mins = parseFlexibleInt(summary["minutesAsleep"] ?? summary["totalMinutesAsleep"]) {
                    totalMin += mins
                } else if let dur = sleepObj["durationSeconds"] {
                    totalMin += (parseFlexibleInt(dur) ?? 0) / 60
                }
                if let stages = sleepObj["stages"] as? [[String: Any]] {
                    for stage in stages {
                        let type = (stage["type"] as? String ?? "").uppercased()
                        let secs = parseFlexibleInt(stage["durationSeconds"]) ?? ((parseFlexibleInt(stage["minutes"]) ?? 0) * 60)
                        let mins = secs / 60
                        if type.contains("DEEP") { deepMin += mins }
                        else if type.contains("LIGHT") { lightMin += mins }
                        else if type.contains("REM") { remMin += mins }
                    }
                }
            }
            if totalMin == 0 && (deepMin + lightMin + remMin) > 0 {
                totalMin = deepMin + lightMin + remMin
            }
            if totalMin > 0 { sleepTotal = totalMin }
            if deepMin > 0 { sleepDeep = deepMin }
            if lightMin > 0 { sleepLight = lightMin }
            if remMin > 0 { sleepRem = remMin }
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

    /// Legacy Fitbit JSON parser retained for backward-compatible tests.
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
           let root = try? JSONSerialization.jsonObject(with: activityJSON) as? [String: Any],
           let summary = root["summary"] as? [String: Any] {
            steps = summary["steps"] as? Int
            calories = summary["caloriesOut"] as? Int
            let fairly = summary["fairlyActiveMinutes"] as? Int ?? 0
            let very = summary["veryActiveMinutes"] as? Int ?? 0
            if summary["fairlyActiveMinutes"] != nil || summary["veryActiveMinutes"] != nil {
                activeMinutes = fairly + very
            }
            if let distances = summary["distances"] as? [[String: Any]],
               let totalDist = distances.first(where: { ($0["activity"] as? String) == "total" }),
               let dist = totalDist["distance"] as? Double {
                distanceKm = dist
            }
        }

        if let heartJSON,
           let root = try? JSONSerialization.jsonObject(with: heartJSON) as? [String: Any],
           let list = root["activities-heart"] as? [[String: Any]],
           let first = list.first,
           let value = first["value"] as? [String: Any] {
            restingHR = value["restingHeartRate"] as? Int
        }

        if let sleepJSON,
           let root = try? JSONSerialization.jsonObject(with: sleepJSON) as? [String: Any],
           let summary = root["summary"] as? [String: Any] {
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

    private static func firstDailyRollupPoint(from data: Data?) -> [String: Any]? {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["dailyRollupDataPoints"] as? [[String: Any]] else {
            return nil
        }
        return list.first
    }

    private static func parseFlexibleInt(_ raw: Any?) -> Int? {
        if let intVal = raw as? Int { return intVal }
        if let dblVal = raw as? Double { return Int(round(dblVal)) }
        if let str = raw as? String {
            if let intVal = Int(str) { return intVal }
            if let dblVal = Double(str) { return Int(round(dblVal)) }
        }
        return nil
    }

    private static func parseFlexibleDouble(_ raw: Any?) -> Double? {
        if let dblVal = raw as? Double { return dblVal }
        if let intVal = raw as? Int { return Double(intVal) }
        if let str = raw as? String { return Double(str) }
        return nil
    }
}

extension FitbitService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWindow
        }
        if let firstScene = scenes.first {
            return ASPresentationAnchor(windowScene: firstScene)
        }
        return ASPresentationAnchor()
    }
}
