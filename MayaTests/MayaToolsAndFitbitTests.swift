import Foundation
import SwiftData
import XCTest
@testable import Maya

final class MayaToolsAndFitbitTests: XCTestCase {
    override func tearDown() {
        ToolsMockURLProtocol.setHandler(nil)
        super.tearDown()
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ToolsMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    // MARK: - Vertex AI Multi-Turn Tool Calling + Google Search Grounding

    func testVertexAIAgentLoopChainsLocalToolsAndGroundedWebSearch() async throws {
        var callCount = 0
        var sawGoogleSearchTool = false

        ToolsMockURLProtocol.setHandler { request in
            callCount += 1
            let bodyData = Self.readBody(from: request)
            let bodyJSON = bodyData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }

            if let tools = bodyJSON?["tools"] as? [[String: Any]],
               tools.contains(where: { $0["googleSearch"] != nil }) {
                sawGoogleSearchTool = true
                let groundedJSON = """
                {"candidates":[{"content":{"role":"model","parts":[{"text":"À Paris il fait 16 degrés et ensoleillé."}]}}]}
                """.data(using: .utf8)!
                let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (http, groundedJSON)
            }

            if callCount == 1 {
                let fnCallJSON = """
                {
                  "candidates": [{
                    "content": {
                      "role": "model",
                      "parts": [
                        { "functionCall": { "name": "get_current_location", "args": {} } },
                        { "functionCall": { "name": "web_search", "args": { "query": "météo Paris" } } }
                      ]
                    }
                  }]
                }
                """.data(using: .utf8)!
                let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (http, fnCallJSON)
            }

            let finalJSON = """
            {"candidates":[{"content":{"role":"model","parts":[{"text":"Tu es à Paris où il fait 16 degrés avec du soleil."}]}}]}
            """.data(using: .utf8)!
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, finalJSON)
        }

        let service = AIService(session: makeMockSession())
        let config = AIRequestConfig(
            model: "gemini-2.5-flash-lite",
            apiKey: "vertex-key",
            userFirstName: "Raphaël",
            webSearchEnabled: true,
            toolsEnabled: true
        )

        let result = try await service.generateReply(
            history: [AIChatTurn(role: .user, text: "Quel temps fait-il ici ?")],
            config: config,
            toolExecutor: { call in
                if call.name == "get_current_location" {
                    return "Position actuelle : Paris, France"
                }
                return "ok"
            },
            onToolActivity: nil
        )

        XCTAssertTrue(sawGoogleSearchTool)
        XCTAssertEqual(result.executedTools, ["get_current_location", "web_search"])
        XCTAssertEqual(result.text, "Tu es à Paris où il fait 16 degrés avec du soleil.")
    }

    // MARK: - MayaToolsExecutor End-to-End Tests

    @MainActor
    func testToolsExecutorHandlesNotesCalendarRemindersAlarmsContactsAndFitbit() async throws {
        let suiteName = "maya.tools.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        settings.alarmShortcutName = "Maya Réveil"
        settings.fitbitClientID = "FITBIT123"

        let locationMock = MockLocationProvider()
        let calendarMock = MockCalendarProvider()
        let alarmMock = MockAlarmProvider()
        let contactsMock = MockContactsProvider()
        let fitbitMock = MockFitbitProvider()

        let schema = Schema([
            Conversation.self, Message.self, MayaNote.self, MayaMemory.self,
            VoiceProfile.self, MealEntry.self, SavedSpot.self, HabitEntry.self, SavedPlace.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )

        let executor = MayaToolsExecutor(
            settings: settings,
            locationService: locationMock,
            calendarService: calendarMock,
            alarmService: alarmMock,
            contactsService: contactsMock,
            fitbitService: fitbitMock,
            audioRouteProvider: { "Ray-Ban Meta" }
        )
        executor.attachModelContext(container.mainContext)

        // 1. Location
        let locResult = await executor.execute(AIToolCall(name: "get_current_location", arguments: [:]))
        XCTAssertTrue(locResult.contains("Paris"))

        // 2. Calendar create + list
        let createEv = await executor.execute(AIToolCall(name: "create_calendar_event", arguments: [
            "title": "Dentiste",
            "start_iso": "2026-12-22T14:30",
            "duration_minutes": "45"
        ]))
        XCTAssertTrue(createEv.contains("Dentiste"))
        let listEv = await executor.execute(AIToolCall(name: "get_calendar_events", arguments: ["days_ahead": "2"]))
        XCTAssertTrue(listEv.contains("Dentiste"))

        // 3. Reminders
        let createRem = await executor.execute(AIToolCall(name: "create_reminder", arguments: ["title": "Acheter du pain"]))
        XCTAssertTrue(createRem.contains("Acheter du pain"))

        // 4. SwiftData Notes create -> search -> delete
        _ = await executor.execute(AIToolCall(name: "create_note", arguments: ["title": "Courses", "body": "Lait et café"]))
        let foundNote = await executor.execute(AIToolCall(name: "search_notes", arguments: ["query": "café"]))
        XCTAssertTrue(foundNote.contains("Courses"))
        let deletedNote = await executor.execute(AIToolCall(name: "delete_note", arguments: ["title_query": "Courses"]))
        XCTAssertTrue(deletedNote.contains("supprimée"))

        // 5. Timer & Alarm with Apple Clock Shortcut
        let timerRes = await executor.execute(AIToolCall(name: "set_timer", arguments: ["seconds": "300", "label": "Pâtes"]))
        XCTAssertTrue(timerRes.contains("300 secondes"))
        let alarmRes = await executor.execute(AIToolCall(name: "set_alarm", arguments: [
            "hour": "7",
            "minute": "30",
            "label": "Réveil",
            "use_clock_shortcut": "true"
        ]))
        XCTAssertTrue(alarmRes.contains("Maya Réveil"))
        XCTAssertEqual(alarmMock.lastShortcutName, "Maya Réveil")
        XCTAssertEqual(alarmMock.lastShortcutInput, "07:30")

        // 6. Fitbit Health
        let fitbitRes = await executor.execute(AIToolCall(name: "get_fitbit_health", arguments: ["date": "today"]))
        XCTAssertTrue(fitbitRes.contains("9420"))
        XCTAssertTrue(fitbitRes.contains("58 bpm"))

        // 7. Contacts, Maps & Device Status
        let contactRes = await executor.execute(AIToolCall(name: "search_contacts", arguments: ["query": "Maman"]))
        XCTAssertTrue(contactRes.contains("0600000000"))
        let mapsRes = await executor.execute(AIToolCall(name: "trigger_phone_action", arguments: ["action": "maps", "target": "Tour Eiffel"]))
        XCTAssertTrue(mapsRes.contains("Tour Eiffel"))
        let devRes = await executor.execute(AIToolCall(name: "get_device_status", arguments: [:]))
        XCTAssertTrue(devRes.contains("84 %"))
        XCTAssertTrue(devRes.contains("Ray-Ban Meta"))

        // 8. Persistent Cross-Session Memory (save_memory, deduplication, recall, forget, history search, speaker context)
        let savedMem = await executor.execute(AIToolCall(name: "save_memory", arguments: [
            "fact": "Prend son café sans sucre",
            "category": "préférence",
            "speaker_name": "Raphaël"
        ]))
        XCTAssertTrue(savedMem.contains("Mémorisé"))
        let dupMem = await executor.execute(AIToolCall(name: "save_memory", arguments: [
            "fact": "prend son café sans sucre",
            "speaker_name": "Raphaël"
        ]))
        XCTAssertTrue(dupMem.contains("Déjà mémorisé"))
        let recalled = await executor.execute(AIToolCall(name: "recall_memories", arguments: [
            "query": "café",
            "speaker_name": "Raphaël"
        ]))
        XCTAssertTrue(recalled.contains("Prend son café sans sucre"))

        let tempMem = await executor.execute(AIToolCall(name: "save_memory", arguments: [
            "fact": "Aime la pluie",
            "speaker_name": "Sarah"
        ]))
        XCTAssertTrue(tempMem.contains("Sarah"))
        let forgot = await executor.execute(AIToolCall(name: "forget_memory", arguments: ["query": "pluie"]))
        XCTAssertTrue(forgot.contains("oublié"))

        let pastConv = Conversation(title: "Météo Lyon")
        container.mainContext.insert(pastConv)
        let q = Message(role: .user, content: "Quel temps à Lyon ?", conversation: pastConv)
        let a = Message(role: .assistant, content: "18 degrés et soleil.", conversation: pastConv)
        container.mainContext.insert(q)
        container.mainContext.insert(a)
        pastConv.messages.append(contentsOf: [q, a])
        try? container.mainContext.save()

        let historyHit = await executor.execute(AIToolCall(name: "search_conversation_history", arguments: ["query": "Lyon"]))
        XCTAssertTrue(historyHit.contains("Météo Lyon"))

        let activeSpeaker = SpeakerIdentificationResult(
            profileID: UUID(),
            name: "Raphaël",
            relationship: "Propriétaire",
            similarity: 0.91
        )
        let summary = executor.buildMemoryContextSummary(
            excludingConversationID: nil,
            activeSpeaker: activeSpeaker
        )
        XCTAssertTrue(summary.contains("Raphaël"))
        XCTAssertTrue(summary.contains("91 %"))
        XCTAssertTrue(summary.contains("Prend son café sans sucre"))
        XCTAssertTrue(summary.contains("Quel temps à Lyon ?"))
    }

    // MARK: - Fitbit PKCE, JSON Parsing & Auto Token Refresh Tests

    func testFitbitPKCEChallengeIsURLSafeSHA256() {
        // RFC 7636 Appendix B test vector
        let pkce = FitbitPKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(pkce.codeChallenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @MainActor
    func testFitbitParsesActivityHeartSleepAndRefreshesTokenOn401() async throws {
        let keychain = TestFitbitKeychain()
        try keychain.save("expired-token", for: .fitbitAccessToken)
        try keychain.save("valid-refresh", for: .fitbitRefreshToken)

        var refreshed = false

        ToolsMockURLProtocol.setHandler { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr.contains("oauth2.googleapis.com/token") {
                refreshed = true
                let tokenJSON = """
                {"access_token":"fresh-token","refresh_token":"fresh-refresh"}
                """.data(using: .utf8)!
                let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (http, tokenJSON)
            }

            if request.value(forHTTPHeaderField: "Authorization") == "Bearer expired-token" {
                let http = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
                return (http, Data())
            }

            if urlStr.contains("/dataTypes/steps/") {
                let json = """
                { "dailyRollupDataPoints": [{ "steps": { "countSum": "8150" } }] }
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, json)
            }

            if urlStr.contains("/dataTypes/distance/") {
                let json = """
                { "dailyRollupDataPoints": [{ "distance": { "metersSum": 6120 } }] }
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, json)
            }

            if urlStr.contains("/dataTypes/total-calories/") {
                let json = """
                { "dailyRollupDataPoints": [{ "totalCalories": { "energyKilocalories": 2140.2 } }] }
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, json)
            }

            if urlStr.contains("/dataTypes/active-minutes/") {
                let json = """
                { "dailyRollupDataPoints": [{ "activeMinutes": { "minutesSum": 40 } }] }
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, json)
            }

            if urlStr.contains("/dataTypes/daily-resting-heart-rate/") {
                let json = """
                { "dailyRollupDataPoints": [{ "dailyRestingHeartRate": { "beatsPerMinute": 61 } }] }
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, json)
            }

            let sleepJSON = """
            {
              "reconciledDataPoints": [{
                "sleep": {
                  "summary": { "minutesAsleep": 455 },
                  "stages": [
                    { "type": "DEEP", "durationSeconds": 5520 },
                    { "type": "LIGHT", "durationSeconds": 15000 },
                    { "type": "REM", "durationSeconds": 6780 }
                  ]
                }
              }]
            }
            """.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, sleepJSON)
        }

        let service = FitbitService(keychain: keychain, session: makeMockSession())
        let summary = try await service.fetchHealthSummary(
            date: "today",
            clientID: "306637181499-abc123.apps.googleusercontent.com"
        )

        XCTAssertTrue(refreshed)
        XCTAssertEqual(keychain.load(.fitbitAccessToken), "fresh-token")
        XCTAssertEqual(summary.steps, 8150)
        XCTAssertEqual(summary.caloriesBurned, 2140)
        XCTAssertEqual(summary.activeMinutes, 40)
        XCTAssertEqual(summary.restingHeartRate, 61)
        XCTAssertEqual(summary.sleepTotalMinutes, 455)
        XCTAssertEqual(summary.sleepDeepMinutes, 92)
        XCTAssertTrue(summary.formattedSummary.contains("7 h 35"))
    }

    func testFlexibleDateParserSupportsLocalAndISOFormats() {
        XCTAssertNotNil(CalendarRemindersService.parseFlexibleDate("2026-12-22T14:30"))
        XCTAssertNotNil(CalendarRemindersService.parseFlexibleDate("2026-12-22T14:30:00Z"))
        XCTAssertNotNil(CalendarRemindersService.parseFlexibleDate("2026-12-22 09:00"))
        XCTAssertNil(CalendarRemindersService.parseFlexibleDate("not-a-date"))
    }

    private static func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n > 0 { data.append(buffer, count: n) } else { break }
        }
        return data
    }
}

// MARK: - Mocks

@MainActor
private final class MockLocationProvider: LocationProviding {
    func fetchCurrentLocation() async throws -> UserLocationSnapshot {
        UserLocationSnapshot(latitude: 48.8566, longitude: 2.3522, city: "Paris", postalCode: "75001", street: "Rue de Rivoli", country: "France")
    }
}

@MainActor
private final class MockCalendarProvider: CalendarRemindersProviding {
    var storedEvents: [CalendarEventDTO] = []
    var storedReminders: [ReminderDTO] = []

    func fetchEvents(daysAhead: Int) async throws -> [CalendarEventDTO] { storedEvents }

    func createEvent(title: String, startDate: Date, durationMinutes: Int, location: String?, notes: String?) async throws -> CalendarEventDTO {
        let dto = CalendarEventDTO(title: title, startDate: startDate, endDate: startDate.addingTimeInterval(TimeInterval(durationMinutes * 60)), isAllDay: false, location: location)
        storedEvents.append(dto)
        return dto
    }

    func fetchReminders(includeCompleted: Bool) async throws -> [ReminderDTO] { storedReminders }

    func createReminder(title: String, dueDate: Date?, notes: String?) async throws -> ReminderDTO {
        let dto = ReminderDTO(title: title, dueDate: dueDate, notes: notes, isCompleted: false)
        storedReminders.append(dto)
        return dto
    }
}

@MainActor
private final class MockAlarmProvider: AlarmTimerProviding {
    var lastShortcutName: String?
    var lastShortcutInput: String?

    func scheduleTimer(seconds: Int, label: String) async throws -> Date {
        Date().addingTimeInterval(TimeInterval(seconds))
    }

    func scheduleLocalAlarm(hour: Int, minute: Int, label: String) async throws -> Date {
        Date().addingTimeInterval(3600)
    }

    func listPendingAlerts() async -> [String] { [] }
    func cancelAllAlerts() async {}

    func runAppleShortcut(name: String, inputText: String?) async -> Bool {
        lastShortcutName = name
        lastShortcutInput = inputText
        return true
    }
}

@MainActor
private final class MockContactsProvider: ContactsAndActionsProviding {
    func searchContacts(query: String) async throws -> [ContactMatchDTO] {
        [ContactMatchDTO(fullName: "Maman", phoneNumbers: ["0600000000"], emails: ["maman@example.com"])]
    }
    func openPhoneCall(phoneNumber: String) async -> Bool { true }
    func openSMS(phoneNumber: String, messageBody: String?) async -> Bool { true }
    func openMapsDirections(destination: String) async -> Bool { true }
    func getDeviceStatus(audioRoute: String) -> DeviceStatusSnapshot {
        DeviceStatusSnapshot(batteryPercent: 84, batteryStateDescription: "sur batterie", localDateTimeFormatted: "lundi 21 décembre 2026 à 09:00", audioRoute: audioRoute)
    }
}

@MainActor
private final class MockFitbitProvider: FitbitProviding {
    var isConnected: Bool = true
    func connect(clientID: String, clientSecret: String?) async throws {}
    func disconnect() { isConnected = false }
    func fetchHealthSummary(date: String, clientID: String) async throws -> FitbitHealthSummary {
        FitbitHealthSummary(
            date: date,
            steps: 9420,
            distanceKm: 7.1,
            caloriesBurned: 2300,
            activeMinutes: 48,
            restingHeartRate: 58,
            sleepTotalMinutes: 460,
            sleepDeepMinutes: 95,
            sleepLightMinutes: 255,
            sleepRemMinutes: 110
        )
    }
}

private final class TestFitbitKeychain: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var map: [KeychainKey: String] = [:]

    func save(_ value: String, for key: KeychainKey) throws {
        lock.lock(); map[key] = value; lock.unlock()
    }
    func load(_ key: KeychainKey) -> String? {
        lock.lock(); defer { lock.unlock() }; return map[key]
    }
    func delete(_ key: KeychainKey) throws {
        lock.lock(); map.removeValue(forKey: key); lock.unlock()
    }
}

private final class ToolsMockURLProtocol: URLProtocol {
    typealias Handler = (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let lock = NSLock()
    private static var handler: Handler?

    static func setHandler(_ newHandler: Handler?) {
        lock.lock(); handler = newHandler; lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let current = Self.handler
        Self.lock.unlock()
        guard let current else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try current(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
