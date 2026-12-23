import Foundation
import SwiftData
import XCTest
@testable import Maya

final class MayaV5FeaturesTests: XCTestCase {

    // MARK: - 1. Stop-Only Barge-In (Works on iPhone Speaker, Rejects "Maya")

    func testStopBargeInOnlyMatchesStopAndRejectsMaya() {
        XCTAssertTrue(IntentClassifier.isStopBargeInPhrase("stop"))
        XCTAssertTrue(IntentClassifier.isStopBargeInPhrase("Stop!"))
        XCTAssertTrue(IntentClassifier.isStopBargeInPhrase("eh stop"))
        XCTAssertTrue(IntentClassifier.isStopBargeInPhrase("stop maintenant"))

        // "Maya" and "attends" must NOT interrupt speech anymore
        XCTAssertFalse(IntentClassifier.isStopBargeInPhrase("Maya"))
        XCTAssertFalse(IntentClassifier.isStopBargeInPhrase("Maya attends"))
        XCTAssertFalse(IntentClassifier.isStopBargeInPhrase("attends"))
        XCTAssertFalse(IntentClassifier.isStopBargeInPhrase("bonjour"))
    }

    @MainActor
    func testStopInterruptsSpeakingEvenOnIPhoneSpeakerWhileMayaDoesNot() async throws {
        let suite = "maya.v5.bargein.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        settings.streamingVoiceEnabled = false
        settings.bargeInEnabled = true

        let keychain = V5MemoryKeychain()
        try keychain.save("fake-vertex-key", for: .vertexAPIKey)

        let audio = V5MockAudioSession()
        audio.currentRoute = .defaultPhone // NOT Bluetooth: must still work on iPhone speaker!

        let speech = V5MockSpeechRecognition()
        let tts = V5BlockingSpeechSynthesis()
        let ai = V5MockAIService()
        ai.nextReply = "Voici une explication assez longue pour tester l'interruption."

        let container = try makeInMemoryContainer()
        let controller = MayaAssistantController(
            settings: settings,
            keychain: keychain,
            audioSession: audio,
            remoteCommands: V5MockRemoteCommands(),
            speechRecognition: speech,
            speechSynthesis: tts,
            aiService: ai,
            fitbitService: V5MockFitbit(),
            locationService: V5MockLocation(),
            alarmService: V5MockAlarms(),
            contactsService: V5MockContacts(),
            soundCues: V5MockSoundCues(),
            endOfUtteranceSilence: 0.05,
            spokenPointConfirmDelay: 0.01,
            inactivityTimeout: 1.0
        )
        controller.attachModelContext(container.mainContext)
        defer { controller.deactivateCompletely() }

        await controller.activateStandby()
        speech.emitTranscript("Maya raconte moi une histoire", isFinal: true)

        try await waitUntil(label: "enter speaking", controller: controller, tts: tts) {
            controller.phase == .speaking && tts.isCurrentlySpeaking
        }

        // Saying "Maya" while speaking must NOT stop Maya
        speech.emitTranscript("Maya", isFinal: false)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(tts.isCurrentlySpeaking, "Saying 'Maya' must no longer interrupt speech")
        XCTAssertEqual(tts.stopCount, 0)

        // Saying "Stop" while speaking MUST interrupt Maya immediately even on iPhone speaker
        speech.emitTranscript("stop", isFinal: false)
        try await waitUntil(label: "stop barge-in to standby", controller: controller, tts: tts) {
            !tts.isCurrentlySpeaking && controller.phase == .standby
        }
        XCTAssertGreaterThanOrEqual(tts.stopCount, 1)
        XCTAssertFalse(tts.spokenTexts.contains("Tu veux répondre ?"))
    }

    // MARK: - 2. Real SwiftData Deletions (Conversations, Water, Sport, Meals, Memory)

    @MainActor
    func testRealSwiftDataDeletionToolsActuallyRemoveRecords() async throws {
        let suite = "maya.v5.delete.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let container = try makeInMemoryContainer()
        let ctx = container.mainContext

        // Seed 2 conversations, 2 water entries (qty 2 + qty 1), 1 sport entry, 2 meals, 2 memories
        let conv1 = Conversation(title: "Recette crêpes", updatedAt: Date().addingTimeInterval(-3600))
        ctx.insert(conv1)
        let msg1 = Message(role: .user, content: "Donne-moi une recette de crêpes", conversation: conv1)
        ctx.insert(msg1)
        conv1.messages.append(msg1)

        let conv2 = Conversation(title: "Météo Paris", updatedAt: Date().addingTimeInterval(-120))
        ctx.insert(conv2)

        ctx.insert(HabitEntry(habitType: "eau", quantity: 2, unit: "verre"))
        ctx.insert(HabitEntry(habitType: "eau", quantity: 1, unit: "verre"))
        ctx.insert(HabitEntry(habitType: "sport", quantity: 1, unit: "séance", note: "Jambes"))

        ctx.insert(MealEntry(name: "Burger maison", mealType: "Dîner", calories: 780, proteinGrams: 40))
        ctx.insert(MealEntry(name: "Salade verte", mealType: "Déjeuner", calories: 250, proteinGrams: 12))

        ctx.insert(MayaMemory(fact: "Aime le thé vert", category: "préférence", speakerName: "Raphaël"))
        ctx.insert(MayaMemory(fact: "Habite à Lyon", category: "général", speakerName: "Raphaël"))
        try ctx.save()

        let executor = MayaToolsExecutor(
            settings: settings,
            locationService: V5MockLocation(),
            calendarService: V5MockCalendar(),
            alarmService: V5MockAlarms(),
            contactsService: V5MockContacts(),
            fitbitService: V5MockFitbit(),
            audioRouteProvider: { "Micro iPhone" }
        )
        executor.attachModelContext(ctx)

        // 1. Delete specific conversation by keyword
        let delConvRes = await executor.execute(AIToolCall(name: "delete_conversation", arguments: ["query": "crêpes", "scope": "matching"]))
        XCTAssertTrue(delConvRes.contains("supprimée"))
        let remainingConvs = try ctx.fetch(FetchDescriptor<Conversation>())
        XCTAssertEqual(remainingConvs.count, 1)
        XCTAssertEqual(remainingConvs.first?.title, "Météo Paris")

        // 2. Delete 1 water glass -> total drops from 3 to 2
        let delWater1 = await executor.execute(AIToolCall(name: "delete_habit", arguments: ["habit_type": "eau", "scope": "last", "count": "1"]))
        XCTAssertTrue(delWater1.contains("2 / 8"))

        // 3. Delete sport session -> 0 sport entries left
        let delSport = await executor.execute(AIToolCall(name: "delete_habit", arguments: ["habit_type": "sport", "scope": "all"]))
        XCTAssertTrue(delSport.contains("supprimée"))
        let remainingHabits = try ctx.fetch(FetchDescriptor<HabitEntry>())
        XCTAssertTrue(remainingHabits.allSatisfy { $0.habitType == "eau" })
        XCTAssertEqual(Int(round(remainingHabits.reduce(0) { $0 + $1.quantity })), 2)

        // 4. Delete specific meal
        let delMeal = await executor.execute(AIToolCall(name: "delete_meal", arguments: ["query": "burger", "scope": "matching"]))
        XCTAssertTrue(delMeal.contains("Burger maison"))
        let remainingMeals = try ctx.fetch(FetchDescriptor<MealEntry>())
        XCTAssertEqual(remainingMeals.count, 1)
        XCTAssertEqual(remainingMeals.first?.name, "Salade verte")

        // 5. Forget memory with "all"
        let delMem = await executor.execute(AIToolCall(name: "forget_memory", arguments: ["query": "all"]))
        XCTAssertTrue(delMem.contains("2 souvenirs"))
        let remainingMems = try ctx.fetch(FetchDescriptor<MayaMemory>())
        XCTAssertTrue(remainingMems.isEmpty)
    }

    @MainActor
    func testDeletionRequestsNeverBypassToolCallingViaFastStreaming() {
        XCTAssertFalse(MayaAssistantController.shouldUseFastStreaming(for: "Supprime ma dernière conversation"))
        XCTAssertFalse(MayaAssistantController.shouldUseFastStreaming(for: "Efface mes verres d'eau d'aujourd'hui"))
        XCTAssertFalse(MayaAssistantController.shouldUseFastStreaming(for: "Retire ma séance de sport"))
        XCTAssertFalse(MayaAssistantController.shouldUseFastStreaming(for: "Oublie ce que je t'ai dit"))
        XCTAssertTrue(MayaAssistantController.shouldUseFastStreaming(for: "Explique-moi la relativité générale"))
    }

    // MARK: - 3. Permanent Keyboard Silent Mode

    @MainActor
    func testKeyboardSilentSubmissionPersistsReplyWithoutSpeaking() async throws {
        let suite = "maya.v5.kb.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let keychain = V5MemoryKeychain()
        try keychain.save("fake-vertex-key", for: .vertexAPIKey)

        let speech = V5MockSpeechRecognition()
        let tts = V5BlockingSpeechSynthesis()
        tts.blockUntilStopped = false
        let ai = V5MockAIService()
        ai.nextReply = "La capitale du Japon est Tokyo."

        let container = try makeInMemoryContainer()
        let controller = MayaAssistantController(
            settings: settings,
            keychain: keychain,
            audioSession: V5MockAudioSession(),
            remoteCommands: V5MockRemoteCommands(),
            speechRecognition: speech,
            speechSynthesis: tts,
            aiService: ai,
            fitbitService: V5MockFitbit(),
            locationService: V5MockLocation(),
            alarmService: V5MockAlarms(),
            contactsService: V5MockContacts(),
            soundCues: V5MockSoundCues()
        )
        controller.attachModelContext(container.mainContext)
        defer { controller.deactivateCompletely() }

        controller.submitKeyboardPrompt("Quelle est la capitale du Japon ?", silent: true)
        try await waitUntil(label: "keyboard silent reply", controller: controller, tts: tts) {
            controller.liveTranscript == "La capitale du Japon est Tokyo."
        }

        XCTAssertTrue(tts.spokenTexts.isEmpty, "Silent keyboard mode must NOT speak out loud")
        let convs = try container.mainContext.fetch(FetchDescriptor<Conversation>())
        XCTAssertEqual(convs.count, 1)
        XCTAssertEqual(convs.first?.messages.count, 2)
    }

    // MARK: - 4. Kokoro Local TTS (ff_siwis) URL & Defaults

    @MainActor
    func testKokoroURLNormalizationAndSiwisDefaults() {
        let suite = "maya.v5.kokoro.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.kokoroVoiceID, "ff_siwis")
        XCTAssertEqual(settings.kokoroSpeed, 1.0, accuracy: 0.001)

        XCTAssertEqual(
            SpeechSynthesisService.kokoroSpeechURL(from: "100.82.10.5:8880")?.absoluteString,
            "http://100.82.10.5:8880/v1/audio/speech"
        )
        XCTAssertEqual(
            SpeechSynthesisService.kokoroSpeechURL(from: "http://192.168.1.42:8880/")?.absoluteString,
            "http://192.168.1.42:8880/v1/audio/speech"
        )
        XCTAssertEqual(
            SpeechSynthesisService.kokoroSpeechURL(from: "https://tts.example.com/v1")?.absoluteString,
            "https://tts.example.com/v1/audio/speech"
        )
        XCTAssertEqual(
            SpeechSynthesisService.kokoroVoicesURL(from: "http://100.82.10.5:8880")?.absoluteString,
            "http://100.82.10.5:8880/v1/audio/voices"
        )
    }

    // MARK: - 5. Google Health / Fitbit OAuth Validation & Reversed iOS Redirect URI

    func testGoogleHealthOAuthValidationAndReversedRedirectURI() {
        XCTAssertEqual(FitbitService.validateClientID(""), .missingClientID)

        if case .invalidClientIDFormat(let msg) = FitbitService.validateClientID("AIzaSyD-google-cloud-api-key") {
            XCTAssertTrue(msg.contains("apps.googleusercontent.com"))
        } else {
            XCTFail("Expected invalidClientIDFormat for Google Cloud API key")
        }

        if case .invalidClientIDFormat(let msg) = FitbitService.validateClientID("23QWER") {
            XCTAssertTrue(msg.contains("dev.fitbit.com"))
        } else {
            XCTFail("Expected invalidClientIDFormat for retired legacy Fitbit Client ID")
        }

        let validIOSClientID = "306637181499-abc123def.apps.googleusercontent.com"
        XCTAssertNil(FitbitService.validateClientID(validIOSClientID))
        XCTAssertEqual(
            FitbitService.reversedClientIDScheme(from: validIOSClientID),
            "com.googleusercontent.apps.306637181499-abc123def"
        )
        XCTAssertEqual(
            FitbitService.redirectURI(for: validIOSClientID),
            "com.googleusercontent.apps.306637181499-abc123def:/oauth2redirect/google"
        )
    }

    // MARK: - 6. FR/EN Language Detection & Multimodal Audio WAV Encoding

    func testLanguageDetectorAndBidirectionalResolutionAndWAVEncoding() {
        XCTAssertEqual(LanguageDetector.detectLanguage(in: "Hello, how are you doing today?"), .english)
        XCTAssertEqual(LanguageDetector.detectLanguage(in: "Bonjour, comment vas-tu aujourd'hui ?"), .french)
        XCTAssertEqual(LanguageDetector.detectLanguage(in: "Hola, donde esta la estacion de tren?"), .spanish)

        XCTAssertEqual(
            LanguageDetector.resolveTranslationTarget(detectedSource: .english, configuredTarget: .french),
            .french
        )
        XCTAssertEqual(
            LanguageDetector.resolveTranslationTarget(detectedSource: .french, configuredTarget: .french),
            .english
        )

        let pair = LanguageDetector.parseLanguagePair(from: "traduis de l anglais vers le francais")
        XCTAssertEqual(pair.source, .english)
        XCTAssertEqual(pair.target, .french)

        // Verify CapturedVoiceAudio produces a valid 16 kHz RIFF/WAVE clip for Gemini audio translation
        var samples = [Float](repeating: 0, count: 48000)
        for i in 0..<samples.count {
            samples[i] = Float(0.25 * sin(2.0 * .pi * 440.0 * Double(i) / 48000.0))
        }
        let captured = CapturedVoiceAudio(samples: samples, sampleRate: 48000)
        let wav = captured.makeWAVData16kHz()
        XCTAssertNotNil(wav)
        if let wav {
            XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
            XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
            XCTAssertGreaterThan(wav.count, 16000)
        }
    }

    // MARK: - 7. Manual Editing of VoiceProfile Keeps Voiceprint Intact

    @MainActor
    func testEditingVoiceProfileNamePreservesEmbeddingAndSampleCount() throws {
        let container = try makeInMemoryContainer()
        let ctx = container.mainContext

        let originalEmbedding: [Float] = [0.1, 0.2, 0.3, 0.4]
        let profile = VoiceProfile(name: "Raphaël", relationship: "Le maître de MAYA", embedding: originalEmbedding, sampleCount: 3)
        ctx.insert(profile)
        try ctx.save()

        profile.name = "Raph"
        profile.relationship = "Propriétaire"
        try ctx.save()

        let fetched = try ctx.fetch(FetchDescriptor<VoiceProfile>())
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.name, "Raph")
        XCTAssertEqual(fetched.first?.relationship, "Propriétaire")
        XCTAssertEqual(fetched.first?.embedding, originalEmbedding)
        XCTAssertEqual(fetched.first?.sampleCount, 3)
    }

    // MARK: - Helpers

    @MainActor
    private func makeInMemoryContainer() throws -> ModelContainer {
        let schema = Schema([
            Conversation.self, Message.self, MayaNote.self, MayaMemory.self,
            VoiceProfile.self, MealEntry.self, SavedSpot.self, HabitEntry.self, SavedPlace.self
        ])
        return try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
    }

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 4.0,
        label: String = "condition",
        controller: MayaAssistantController? = nil,
        tts: V5BlockingSpeechSynthesis? = nil,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        let diag = "phase=\(String(describing: controller?.phase)), speaking=\(String(describing: tts?.isCurrentlySpeaking)), spoken=\(tts?.spokenTexts ?? []), error=\(controller?.lastErrorMessage ?? "nil")"
        XCTFail("Timed out waiting for \(label) (\(diag))", file: file, line: line)
    }
}

@MainActor
private final class V5MockRemoteCommands: RemoteCommandManaging {
    var onHardwareTrigger: (@MainActor () -> Void)?
    func activate(statusSubtitle: String) {}
    func updateNowPlaying(statusSubtitle: String) {}
    func deactivate() {}
}

@MainActor
private final class V5MockSoundCues: SoundCuePlaying {
    func playEndOfSpeechTum() {}
    func playPauseCue() {}
    func startThinkingPulse() {}
    func stopThinkingPulse() {}
}

// MARK: - Local V5 Mocks

private final class V5MemoryKeychain: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var map: [KeychainKey: String] = [:]
    func save(_ value: String, for key: KeychainKey) throws { lock.lock(); map[key] = value; lock.unlock() }
    func load(_ key: KeychainKey) -> String? { lock.lock(); defer { lock.unlock() }; return map[key] }
    func delete(_ key: KeychainKey) throws { lock.lock(); map.removeValue(forKey: key); lock.unlock() }
}

@MainActor
private final class V5MockAudioSession: AudioSessionManaging {
    var currentRoute: AudioRouteInfo = .defaultPhone
    var onRouteChanged: (@MainActor (AudioRouteInfo) -> Void)?
    var onInterruptionEnded: (@MainActor () -> Void)?
    func configureAndActivate() throws {}
    func startSilentKeepAlive() {}
    func stopSilentKeepAlive() {}
    func deactivate() {}
    func refreshRoute() -> AudioRouteInfo { currentRoute }
}

@MainActor
private final class V5MockSpeechRecognition: SpeechRecognitionProviding {
    var activeSessionID: UUID?
    var transcriptHandler: (@MainActor (UUID, String, Bool) -> Void)?
    var errorHandler: (@MainActor (UUID, Error) -> Void)?

    func requestPermissions() async -> Bool { true }
    func startListening(
        locale: Locale,
        contextualStrings: [String]?,
        onTranscript: @escaping @MainActor (UUID, String, Bool) -> Void,
        onError: @escaping @MainActor (UUID, Error) -> Void
    ) throws -> UUID {
        let id = UUID()
        activeSessionID = id
        transcriptHandler = onTranscript
        errorHandler = onError
        return id
    }
    func stopListening() {
        activeSessionID = nil
        transcriptHandler = nil
        errorHandler = nil
    }
    func emitTranscript(_ text: String, isFinal: Bool) {
        guard let sid = activeSessionID else { return }
        transcriptHandler?(sid, text, isFinal)
    }
}

@MainActor
private final class V5BlockingSpeechSynthesis: SpeechSynthesisProviding {
    var spokenTexts: [String] = []
    var stopCount = 0
    var isCurrentlySpeaking = false
    var blockUntilStopped = true
    private var continuation: CheckedContinuation<Void, Never>?

    func speak(_ text: String, settings: AppSettings, elevenLabsAPIKey: String?, kokoroAPIKey: String?) async {
        spokenTexts.append(text)
        guard blockUntilStopped else { return }
        isCurrentlySpeaking = true
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.continuation = cont
        }
        isCurrentlySpeaking = false
    }

    func stop() {
        stopCount += 1
        let cont = continuation
        continuation = nil
        cont?.resume()
    }

    func fetchElevenLabsVoices(apiKey: String) async throws -> [ElevenLabsVoice] { [] }
}

private final class V5MockAIService: AIServiceProviding, @unchecked Sendable {
    var nextReply = "OK."
    func generateReply(
        history: [AIChatTurn],
        config: AIRequestConfig,
        toolExecutor: (@Sendable (AIToolCall) async -> String)?,
        onToolActivity: (@Sendable (String) -> Void)?
    ) async throws -> AIReplyResult {
        AIReplyResult(text: nextReply, usedModel: config.model, usedFallback: false)
    }
}

@MainActor
private final class V5MockLocation: LocationProviding {
    func fetchCurrentLocation() async throws -> UserLocationSnapshot {
        UserLocationSnapshot(latitude: 48.85, longitude: 2.35, city: "Paris", postalCode: "75001", street: "Rivoli", country: "France")
    }
}

@MainActor
private final class V5MockCalendar: CalendarRemindersProviding {
    func fetchEvents(daysAhead: Int) async throws -> [CalendarEventDTO] { [] }
    func createEvent(title: String, startDate: Date, durationMinutes: Int, location: String?, notes: String?) async throws -> CalendarEventDTO {
        CalendarEventDTO(title: title, startDate: startDate, endDate: startDate.addingTimeInterval(3600), isAllDay: false, location: location)
    }
    func fetchReminders(includeCompleted: Bool) async throws -> [ReminderDTO] { [] }
    func createReminder(title: String, dueDate: Date?, notes: String?) async throws -> ReminderDTO {
        ReminderDTO(title: title, dueDate: dueDate, notes: notes, isCompleted: false)
    }
}

@MainActor
private final class V5MockAlarms: AlarmTimerProviding {
    func scheduleTimer(seconds: Int, label: String) async throws -> Date { Date() }
    func scheduleLocalAlarm(hour: Int, minute: Int, label: String) async throws -> Date { Date() }
    func listPendingAlerts() async -> [String] { [] }
    func cancelAllAlerts() async {}
    func runAppleShortcut(name: String, inputText: String?) async -> Bool { true }
}

@MainActor
private final class V5MockContacts: ContactsAndActionsProviding {
    func searchContacts(query: String) async throws -> [ContactMatchDTO] { [] }
    func openPhoneCall(phoneNumber: String) async -> Bool { true }
    func openSMS(phoneNumber: String, messageBody: String?) async -> Bool { true }
    func openMapsDirections(destination: String) async -> Bool { true }
    func getDeviceStatus(audioRoute: String) -> DeviceStatusSnapshot {
        DeviceStatusSnapshot(batteryPercent: 90, batteryStateDescription: "sur batterie", localDateTimeFormatted: "mercredi", audioRoute: audioRoute)
    }
}

@MainActor
private final class V5MockFitbit: FitbitProviding {
    var isConnected = false
    func connect(clientID: String, clientSecret: String?) async throws {}
    func disconnect() {}
    func fetchHealthSummary(date: String, clientID: String) async throws -> FitbitHealthSummary {
        FitbitHealthSummary(date: date, steps: 0, distanceKm: 0, caloriesBurned: 0, activeMinutes: 0, restingHeartRate: nil, sleepTotalMinutes: nil, sleepDeepMinutes: nil, sleepLightMinutes: nil, sleepRemMinutes: nil)
    }
}
