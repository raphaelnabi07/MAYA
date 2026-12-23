import Foundation
import SwiftData
import XCTest
@testable import Maya

final class ConversationEngineTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var settings: AppSettings!
    private var keychain: InMemoryKeychain!
    private var audio: MockAudioSession!
    private var remote: MockRemoteCommands!
    private var speech: MockSpeechRecognition!
    private var tts: MockSpeechSynthesis!
    private var ai: MockAIService!
    private var photos: MockPhotoLibrary!
    private var camera: MockCameraCapture!
    private var glasses: MockMetaGlasses!
    private var soundCues: MockSoundCues!
    private var terminateCount = 0
    private var container: ModelContainer!
    private var controller: MayaAssistantController!

    @MainActor
    private func setUpHarness() throws {
        suiteName = "maya.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        settings = AppSettings(defaults: defaults)
        settings.userFirstName = "Raphaël"
        settings.photoSource = .iphoneCamera

        keychain = InMemoryKeychain()
        try keychain.save("fake-vertex-key", for: .vertexAPIKey)

        audio = MockAudioSession()
        remote = MockRemoteCommands()
        speech = MockSpeechRecognition()
        tts = MockSpeechSynthesis()
        ai = MockAIService()
        photos = MockPhotoLibrary()
        camera = MockCameraCapture()
        glasses = MockMetaGlasses()
        soundCues = MockSoundCues()
        terminateCount = 0

        let schema = Schema([
            Conversation.self, Message.self, MayaNote.self, MayaMemory.self,
            VoiceProfile.self, MealEntry.self, SavedSpot.self, HabitEntry.self, SavedPlace.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [config])

        controller = MayaAssistantController(
            settings: settings,
            keychain: keychain,
            audioSession: audio,
            remoteCommands: remote,
            speechRecognition: speech,
            speechSynthesis: tts,
            aiService: ai,
            photoLibrary: photos,
            cameraCapture: camera,
            metaGlasses: glasses,
            soundCues: soundCues,
            terminateApp: { [weak self] in
                self?.terminateCount += 1
            },
            endOfUtteranceSilence: 0.08,
            spokenPointConfirmDelay: 0.01,
            inactivityTimeout: 0.25,
            standbyRolloverInterval: 30.0
        )
        controller.attachModelContext(container.mainContext)
    }

    @MainActor
    private func tearDownHarness() {
        controller?.deactivateCompletely()
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
    }

    @MainActor
    func testWakeWordAloneGreetsUserThenFollowsUpAndStopsOnCestTout() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        ai.nextReply = "Il est 14 heures."

        await controller.activateStandby()
        XCTAssertEqual(controller.phase, .standby)
        XCTAssertTrue(audio.isActive)
        XCTAssertTrue(audio.silentKeepAliveRunning)
        XCTAssertTrue(remote.isActive)

        // Say only "Maya"
        speech.emitTranscript("Maya", isFinal: true)
        try await waitUntil { self.controller.phase == .listeningCommand }

        XCTAssertEqual(tts.spokenTexts, ["Je t'écoute Raphaël ?"])

        // Ask question
        speech.emitTranscript("Quelle heure est-il ?", isFinal: false)
        try await waitUntil { self.tts.spokenTexts.count == 3 && self.controller.phase == .listeningCommand }

        XCTAssertEqual(tts.spokenTexts[1], "Il est 14 heures.")
        XCTAssertEqual(tts.spokenTexts[2], "Tu veux répondre ?")
        XCTAssertEqual(ai.receivedHistories.last?.last?.text, "Quelle heure est-il ?")

        // Close with "c'est tout"
        speech.emitTranscript("c'est tout", isFinal: true)
        try await waitUntil { self.controller.phase == .standby }
        XCTAssertNil(controller.activeConversation)
    }

    @MainActor
    func testWakeWordWithInlineRequestSkipsGreetingAndAIQuestionSkipsTuVeuxRepondre() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        ai.nextReply = "Il fait 18 degrés à Lyon. Tu veux la météo de demain ?"

        await controller.activateStandby()
        speech.emitTranscript("Maya quel temps fait-il à Lyon", isFinal: true)

        try await waitUntil { self.tts.spokenTexts.count == 1 && self.controller.phase == .listeningCommand }

        // Should NOT have said "Je t'écoute" nor "Tu veux répondre ?"
        XCTAssertEqual(tts.spokenTexts, ["Il fait 18 degrés à Lyon. Tu veux la météo de demain ?"])
        XCTAssertEqual(ai.receivedHistories.first?.first?.text, "quel temps fait-il à Lyon")
    }

    @MainActor
    func testInactivityTimeoutClosesConversationSilently() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        await controller.activateStandby()
        speech.emitTranscript("Maya", isFinal: true)
        try await waitUntil { self.controller.phase == .listeningCommand }

        let spokenCountBeforeSilence = tts.spokenTexts.count

        // Wait longer than 0.25s inactivityTimeout without speaking
        try await waitUntil(timeout: 1.5) { self.controller.phase == .standby }

        XCTAssertEqual(tts.spokenTexts.count, spokenCountBeforeSilence, "Inactivity close must be completely silent")
        XCTAssertEqual(soundCues.pauseCueCount, 0, "Inactivity close must not play pause cue")
        XCTAssertNil(controller.activeConversation)
    }

    @MainActor
    func testSpokenPointTriggersFastSubmissionAndPlaysTumThinkingAndPauseCues() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        ai.nextReply = "Il fait 20 degrés."

        await controller.activateStandby()

        // Spoken "point" in standby triggers fast submission with "point" stripped
        speech.emitTranscript("Maya quel temps fait-il point", isFinal: false)
        try await waitUntil { self.tts.spokenTexts.count == 2 && self.controller.phase == .listeningCommand }

        XCTAssertEqual(ai.receivedHistories.first?.first?.text, "quel temps fait-il")
        XCTAssertEqual(soundCues.tumCount, 1)
        XCTAssertEqual(soundCues.thinkingStartCount, 1)
        XCTAssertGreaterThanOrEqual(soundCues.thinkingStopCount, 1)

        // Saying "merci Maya" pauses conversation with pause cue and returns to standby
        speech.emitTranscript("merci Maya", isFinal: true)
        try await waitUntil { self.controller.phase == .standby }
        XCTAssertEqual(soundCues.pauseCueCount, 1)
        XCTAssertNil(controller.activeConversation)
    }

    @MainActor
    func testStaleSessionCallbackIsIgnored() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        await controller.activateStandby()
        let staleSessionID = UUID()

        speech.emitTranscript("Maya bonjour", isFinal: true, overrideSessionID: staleSessionID)
        try await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertEqual(controller.phase, .standby)
        XCTAssertTrue(tts.spokenTexts.isEmpty)
    }

    @MainActor
    func testGalleryPhotoCommandReadsLatestPhotoAndSendsToAI() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        let sampleJPEG = Data([0xFF, 0xD8, 0x01, 0x02])
        photos.jpegToReturn = sampleJPEG
        ai.nextReply = "C'est un chat roux sur un canapé."

        await controller.activateStandby()
        speech.emitTranscript("Maya analyse la dernière photo de ma galerie", isFinal: true)

        try await waitUntil { self.ai.receivedHistories.count == 1 && self.controller.phase == .listeningCommand }

        XCTAssertEqual(photos.fetchCount, 1)
        XCTAssertTrue(photos.savedPhotos.isEmpty, "Gallery photo should not be re-saved")
        XCTAssertEqual(ai.receivedHistories.first?.first?.imageJPEGData, sampleJPEG)

        let conversations = try container.mainContext.fetch(FetchDescriptor<Conversation>())
        XCTAssertEqual(conversations.count, 1)
        XCTAssertTrue(conversations[0].hasPhotos)
    }

    @MainActor
    func testLiveCameraCommandRespectsPhotoSourceSetting() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        let phoneJPEG = Data([0xAA, 0xBB])
        let glassesJPEG = Data([0xCC, 0xDD])
        camera.jpegToReturn = phoneJPEG
        glasses.jpegToReturn = glassesJPEG
        ai.nextReply = "Devant toi se trouve un écran ?"

        // 1. iPhone rear camera
        settings.photoSource = .iphoneCamera
        await controller.activateStandby()
        speech.emitTranscript("Maya qu'est-ce qu'il y a devant moi", isFinal: true)
        try await waitUntil { self.camera.captureCount == 1 && self.controller.phase == .listeningCommand }
        XCTAssertEqual(ai.receivedHistories.last?.last?.imageJPEGData, phoneJPEG)

        // End and switch to Meta glasses
        speech.emitTranscript("stop", isFinal: true)
        try await waitUntil { self.controller.phase == .standby }

        settings.photoSource = .metaGlasses
        speech.emitTranscript("Maya qu'est-ce qu'il y a en face de moi", isFinal: true)
        try await waitUntil { self.glasses.captureCount == 1 && self.controller.phase == .listeningCommand }
        XCTAssertEqual(ai.receivedHistories.last?.last?.imageJPEGData, glassesJPEG)
        XCTAssertEqual(photos.savedPhotos, [phoneJPEG, glassesJPEG], "Live photos must be saved to Photos gallery")
    }

    @MainActor
    func testTakePhotoCommandCapturesSavesToGalleryAndReturnsToStandby() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        let snapJPEG = Data([0x11, 0x22, 0x33])
        camera.jpegToReturn = snapJPEG
        settings.photoSource = .iphoneCamera

        await controller.activateStandby()
        speech.emitTranscript("Maya prends une photo", isFinal: true)

        try await waitUntil { self.tts.spokenTexts.count == 1 && self.controller.phase == .standby }

        XCTAssertEqual(camera.captureCount, 1)
        XCTAssertEqual(photos.savedPhotos, [snapJPEG])
        XCTAssertTrue(ai.receivedHistories.isEmpty, "Pure 'prends une photo' does not need an AI call")
        XCTAssertEqual(tts.spokenTexts, ["Photo enregistrée dans ta galerie."])
    }

    @MainActor
    func testAutoStandbyActivatesOnLaunchUnlessManuallyDisabled() async throws {
        try setUpHarness()
        defer { tearDownHarness() }

        XCTAssertFalse(controller.isStandbyEnabled)
        XCTAssertFalse(settings.standbyManuallyDisabled)

        // App opens -> continuous standby activates automatically
        await controller.ensureAutoStandbyIfAllowed()
        XCTAssertTrue(controller.isStandbyEnabled)
        XCTAssertEqual(controller.phase, .standby)

        // User manually disables standby -> auto-standby respects manual disable
        controller.deactivateCompletely()
        XCTAssertTrue(settings.standbyManuallyDisabled)
        XCTAssertFalse(controller.isStandbyEnabled)

        await controller.ensureAutoStandbyIfAllowed()
        XCTAssertFalse(controller.isStandbyEnabled)
        XCTAssertEqual(controller.phase, .idle)

        // User re-enables standby -> flag resets
        await controller.activateStandby()
        XCTAssertFalse(settings.standbyManuallyDisabled)
        XCTAssertTrue(controller.isStandbyEnabled)
    }

    @MainActor
    func testMerciAlonePausesAndWaitsForWakeWordAgain() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        ai.nextReply = "Il est midi."

        await controller.activateStandby()
        speech.emitTranscript("Maya quelle heure est-il", isFinal: true)
        try await waitUntil { self.tts.spokenTexts.count == 2 && self.controller.phase == .listeningCommand }

        let spokenBeforeMerci = tts.spokenTexts.count
        speech.emitTranscript("merci", isFinal: true)
        try await waitUntil { self.controller.phase == .standby }

        XCTAssertEqual(tts.spokenTexts.count, spokenBeforeMerci, "Saying 'merci' must stay silent and return to standby")
        XCTAssertEqual(soundCues.pauseCueCount, 1)

        // Random speech without "Maya" while in standby must be ignored
        speech.emitTranscript("bonjour comment ça va", isFinal: true)
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(controller.phase, .standby)
        XCTAssertEqual(tts.spokenTexts.count, spokenBeforeMerci)
    }

    @MainActor
    func testMayaDesactiveToiShutsDownCleanlyAndKeepsAutoStandbyForNextLaunch() async throws {
        try setUpHarness()
        defer { tearDownHarness() }

        await controller.activateStandby()
        XCTAssertEqual(controller.phase, .standby)

        speech.emitTranscript("Maya désactive-toi", isFinal: true)
        try await waitUntil { self.terminateCount == 1 }

        XCTAssertEqual(tts.spokenTexts, ["À bientôt."])
        XCTAssertFalse(controller.isStandbyEnabled)
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertFalse(audio.isActive)
        XCTAssertFalse(settings.standbyManuallyDisabled, "Next manual launch should auto-enable standby again")
    }

    @MainActor
    func testLiveSpeakerIdentificationInjectsRecognizedSpeakerIntoAIContext() async throws {
        try setUpHarness()
        defer { tearDownHarness() }

        // Create a synthetic voice sample & enroll Sarah's VoiceProfile
        var samples = [Float](repeating: 0, count: 16000)
        for i in 0..<samples.count {
            let t = Double(i) / 16000.0
            samples[i] = Float(0.35 * sin(2.0 * .pi * 220.0 * t) + 0.25 * sin(2.0 * .pi * 800.0 * t))
        }
        let embedding = try XCTUnwrap(SpeakerFeatureExtractor.extractVoiceprint(samples: samples, sampleRate: 16000))
        let sarahProfile = VoiceProfile(name: "Sarah", relationship: "Amie", embedding: embedding, sampleCount: 2)
        container.mainContext.insert(sarahProfile)
        try container.mainContext.save()

        speech.nextAudioSnapshot = CapturedVoiceAudio(samples: samples, sampleRate: 16000)
        ai.nextReply = "Salut Sarah, c'est bien toi !"

        await controller.activateStandby()
        speech.emitTranscript("Maya qui parle", isFinal: true)
        try await waitUntil { self.tts.spokenTexts.count == 2 && self.controller.phase == .listeningCommand }

        XCTAssertEqual(controller.recognizedSpeaker?.name, "Sarah")
        XCTAssertTrue(ai.receivedConfigs.last?.memoryContext.contains("Sarah") == true)
    }

    @MainActor
    func testV4MealPhotoCaptureSavesMealEntryAndPersonalitySwitchWorks() async throws {
        try setUpHarness()
        defer { tearDownHarness() }

        let mealJPEG = Data([0xFF, 0xD8, 0x42, 0x43])
        camera.jpegToReturn = mealJPEG
        ai.nextReply = """
        {"name":"Saumon riz avocat","meal_type":"Dîner","calories":620,"protein_g":42,"carbs_g":52,"fat_g":24,"ingredients":"saumon, riz, avocat","spoken_summary":"Saumon riz avocat, 620 calories, enregistré dans Repas."}
        """

        await controller.activateStandby()

        // 1. Switch personality mode
        speech.emitTranscript("Maya passe en mode coach", isFinal: true)
        try await waitUntil { self.settings.personalityMode == .coach && self.controller.phase == .standby }

        // 2. Capture and log a photographed meal
        speech.emitTranscript("Maya analyse ce repas", isFinal: true)
        try await waitUntil { self.controller.phase == .standby && self.photos.savedPhotos.count == 1 }

        let meals = try container.mainContext.fetch(FetchDescriptor<MealEntry>())
        XCTAssertEqual(meals.count, 1)
        XCTAssertEqual(meals.first?.name, "Saumon riz avocat")
        XCTAssertEqual(meals.first?.calories, 620)
        XCTAssertEqual(meals.first?.proteinGrams, 42)
        XCTAssertEqual(meals.first?.imageData, mealJPEG)
    }

    @MainActor
    func testV4MeetingRecordingSavesSummaryNoteAndOfflineFallbackAnswersLocally() async throws {
        try setUpHarness()
        defer { tearDownHarness() }

        ai.nextReply = """
        {"title":"Point projet Maya","full_note":"Décision : déployer v4.0 cette semaine.","spoken_summary":"Résumé enregistré dans tes notes."}
        """

        await controller.activateStandby()
        speech.emitTranscript("Maya enregistre cette réunion", isFinal: true)
        try await waitUntil { self.controller.specialMode.isActive && self.controller.phase == .listeningCommand }

        speech.emitTranscript("Nous allons déployer la version quatre cette semaine.", isFinal: true)
        try await Task.sleep(nanoseconds: 60_000_000)

        speech.emitTranscript("termine la réunion", isFinal: true)
        try await waitUntil { !self.controller.specialMode.isActive && self.controller.phase == .standby }

        let notes = try container.mainContext.fetch(FetchDescriptor<MayaNote>())
        XCTAssertTrue(notes.contains(where: { $0.title == "Point projet Maya" }))

        // Test offline fallback when network is unavailable
        ai.nextError = URLError(.notConnectedToInternet)
        speech.emitTranscript("Maya quelle heure est-il", isFinal: true)
        try await waitUntil { self.controller.isOfflineFallbackActive && self.controller.phase == .listeningCommand }
        XCTAssertTrue(tts.spokenTexts.last?.contains("hors-ligne") == true)
    }

    @MainActor
    func testHardwareTempleTapStartsAndCutsConversationImmediately() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        await controller.activateStandby()
        XCTAssertEqual(controller.phase, .standby)

        // Tap once -> starts conversation
        remote.simulateTempleTap()
        try await waitUntil { self.controller.phase == .listeningCommand }
        XCTAssertEqual(tts.spokenTexts, ["Je t'écoute Raphaël ?"])

        // Tap again -> cuts conversation immediately and returns to standby
        remote.simulateTempleTap()
        XCTAssertEqual(controller.phase, .standby)
        XCTAssertTrue(tts.stopCount >= 1)
    }

    @MainActor
    func testDeactivateCompletelyCutsAudioSessionAndStandby() async throws {
        try setUpHarness()
        defer { tearDownHarness() }
        await controller.activateStandby()
        XCTAssertTrue(controller.isStandbyEnabled)

        controller.deactivateCompletely()

        XCTAssertFalse(controller.isStandbyEnabled)
        XCTAssertTrue(settings.standbyManuallyDisabled)
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertFalse(audio.isActive)
        XCTAssertFalse(audio.silentKeepAliveRunning)
        XCTAssertFalse(remote.isActive)
    }

    // MARK: - Polling helper for async @MainActor state transitions

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 2.0,
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTFail("Timed out waiting for condition (current phase: \(controller.phase), spoken: \(tts.spokenTexts))")
    }
}

// MARK: - Test Doubles

private final class InMemoryKeychain: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [KeychainKey: String] = [:]

    func save(_ value: String, for key: KeychainKey) throws {
        lock.lock()
        storage[key] = value
        lock.unlock()
    }

    func load(_ key: KeychainKey) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    func delete(_ key: KeychainKey) throws {
        lock.lock()
        storage.removeValue(forKey: key)
        lock.unlock()
    }
}

@MainActor
private final class MockAudioSession: AudioSessionManaging {
    var currentRoute: AudioRouteInfo = .defaultPhone
    var onRouteChanged: (@MainActor (AudioRouteInfo) -> Void)?
    var onInterruptionEnded: (@MainActor () -> Void)?
    var isActive = false
    var silentKeepAliveRunning = false

    func configureAndActivate() throws { isActive = true }
    func startSilentKeepAlive() { silentKeepAliveRunning = true }
    func stopSilentKeepAlive() { silentKeepAliveRunning = false }
    func deactivate() {
        silentKeepAliveRunning = false
        isActive = false
    }
    func refreshRoute() -> AudioRouteInfo { currentRoute }
}

@MainActor
private final class MockRemoteCommands: RemoteCommandManaging {
    var onHardwareTrigger: (@MainActor () -> Void)?
    var isActive = false
    var lastSubtitle: String?

    func activate(statusSubtitle: String) {
        isActive = true
        lastSubtitle = statusSubtitle
    }

    func updateNowPlaying(statusSubtitle: String) {
        lastSubtitle = statusSubtitle
    }

    func deactivate() {
        isActive = false
    }

    func simulateTempleTap() {
        onHardwareTrigger?()
    }
}

@MainActor
private final class MockSpeechRecognition: SpeechRecognitionProviding {
    var permissionGranted = true
    var activeSessionID: UUID?
    var transcriptHandler: (@MainActor (UUID, String, Bool) -> Void)?
    var errorHandler: (@MainActor (UUID, Error) -> Void)?
    var nextAudioSnapshot: CapturedVoiceAudio?

    var lastLocale: Locale?
    var lastContextualStrings: [String]?

    func requestPermissions() async -> Bool { permissionGranted }

    func startListening(
        locale: Locale,
        contextualStrings: [String]?,
        onTranscript: @escaping @MainActor (UUID, String, Bool) -> Void,
        onError: @escaping @MainActor (UUID, Error) -> Void
    ) throws -> UUID {
        let id = UUID()
        activeSessionID = id
        lastLocale = locale
        lastContextualStrings = contextualStrings
        transcriptHandler = onTranscript
        errorHandler = onError
        return id
    }

    func stopListening() {
        activeSessionID = nil
        transcriptHandler = nil
        errorHandler = nil
    }

    func snapshotRecentAudio() -> CapturedVoiceAudio? {
        nextAudioSnapshot
    }

    func emitTranscript(_ text: String, isFinal: Bool, overrideSessionID: UUID? = nil) {
        guard let sid = overrideSessionID ?? activeSessionID else { return }
        transcriptHandler?(sid, text, isFinal)
    }
}

@MainActor
private final class MockSpeechSynthesis: SpeechSynthesisProviding {
    var spokenTexts: [String] = []
    var stopCount = 0

    func speak(_ text: String, settings: AppSettings, elevenLabsAPIKey: String?, kokoroAPIKey: String?) async {
        spokenTexts.append(text)
    }

    func stop() {
        stopCount += 1
    }

    func fetchElevenLabsVoices(apiKey: String) async throws -> [ElevenLabsVoice] {
        []
    }
}

private final class MockAIService: AIServiceProviding, @unchecked Sendable {
    var nextReply = "Réponse par défaut."
    var nextError: Error?
    var receivedHistories: [[AIChatTurn]] = []
    var receivedConfigs: [AIRequestConfig] = []

    func generateReply(
        history: [AIChatTurn],
        config: AIRequestConfig,
        toolExecutor: (@Sendable (AIToolCall) async -> String)?,
        onToolActivity: (@Sendable (String) -> Void)?
    ) async throws -> AIReplyResult {
        receivedHistories.append(history)
        receivedConfigs.append(config)
        if let nextError {
            throw nextError
        }
        return AIReplyResult(text: nextReply, usedModel: config.model, usedFallback: false)
    }
}

private final class MockPhotoLibrary: PhotoLibraryProviding, @unchecked Sendable {
    var jpegToReturn = Data([0xFF, 0xD8])
    var fetchCount = 0
    var savedPhotos: [Data] = []

    func fetchLatestPhotoJPEG() async throws -> Data {
        fetchCount += 1
        return jpegToReturn
    }

    func savePhotoToLibrary(_ jpegData: Data) async throws {
        savedPhotos.append(jpegData)
    }
}

@MainActor
private final class MockCameraCapture: CameraCaptureProviding {
    var jpegToReturn = Data([0xFF, 0xD8])
    var captureCount = 0

    func captureRearPhotoJPEG() async throws -> Data {
        captureCount += 1
        return jpegToReturn
    }
}

@MainActor
private final class MockMetaGlasses: MetaGlassesProviding {
    var connectionState: GlassesConnectionState = .connected(deviceName: "Ray-Ban Meta Gen 2")
    var isSDKAvailable: Bool = true
    var onStateChanged: (@MainActor (GlassesConnectionState) -> Void)?
    var jpegToReturn = Data([0xFF, 0xD8])
    var captureCount = 0

    func configureIfAvailable() {}
    func handleOpenURL(_ url: URL) async {}
    func startRegistration() async throws {}
    func capturePhotoJPEG() async throws -> Data {
        captureCount += 1
        return jpegToReturn
    }
}

@MainActor
private final class MockSoundCues: SoundCuePlaying {
    var tumCount = 0
    var pauseCueCount = 0
    var thinkingStartCount = 0
    var thinkingStopCount = 0

    func playEndOfSpeechTum() { tumCount += 1 }
    func playPauseCue() { pauseCueCount += 1 }
    func startThinkingPulse() { thinkingStartCount += 1 }
    func stopThinkingPulse() { thinkingStopCount += 1 }
}
