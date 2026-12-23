import Combine
import Foundation
import SwiftData
import UIKit

enum MayaSpecialMode: Equatable, Sendable {
    case none
    case liveTranslation(
        source: SupportedSpokenLanguage,
        target: SupportedSpokenLanguage,
        detected: SupportedSpokenLanguage? = nil
    )
    case meetingRecording(startedAt: Date)

    var isActive: Bool {
        if case .none = self { return false }
        return true
    }
}

@MainActor
final class MayaAssistantController: ObservableObject {
    static let shared = MayaAssistantController()

    // MARK: - Published UI State

    @Published private(set) var phase: AssistantPhase = .idle
    @Published private(set) var isStandbyEnabled: Bool = false
    @Published private(set) var liveTranscript: String = ""
    @Published private(set) var activeToolLabel: String?
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var audioRoute: AudioRouteInfo = .defaultPhone
    @Published private(set) var glassesState: GlassesConnectionState = .sdkNotInstalled
    @Published private(set) var activeConversation: Conversation?
    @Published private(set) var recognizedSpeaker: SpeakerIdentificationResult?
    @Published private(set) var detectedSpokenLanguage: SupportedSpokenLanguage = .french
    @Published private(set) var specialMode: MayaSpecialMode = .none
    @Published private(set) var isOfflineFallbackActive: Bool = false

    // MARK: - Dependencies

    let settings: AppSettings
    let keychain: KeychainStoring
    let audioSession: AudioSessionManaging
    let remoteCommands: RemoteCommandManaging
    let speechRecognition: SpeechRecognitionProviding
    let speechSynthesis: SpeechSynthesisProviding
    let aiService: AIServiceProviding
    let photoLibrary: PhotoLibraryProviding
    let cameraCapture: CameraCaptureProviding
    let metaGlasses: MetaGlassesProviding
    let fitbitService: FitbitProviding
    let locationService: LocationProviding
    let alarmService: AlarmTimerProviding
    let contactsService: ContactsAndActionsProviding
    let toolsExecutor: MayaToolsExecuting
    let soundCues: SoundCuePlaying
    let speakerRecognition: SpeakerRecognitionProviding
    private let terminateApp: @MainActor () -> Void

    private var modelContext: ModelContext?

    // MARK: - Configurable Timings (tunable in unit tests)

    private let silenceOverrideForTests: TimeInterval?
    private let spokenPointConfirmDelay: TimeInterval
    private let inactivityTimeout: TimeInterval
    private let standbyRolloverInterval: TimeInterval

    private var effectiveEndOfUtteranceSilence: TimeInterval {
        silenceOverrideForTests ?? settings.endOfUtteranceSilence
    }

    // MARK: - Internal @MainActor Listening & Conversation State
    // All mutable state lives on @MainActor properties (never captured as local vars in @Sendable closures).

    private var activeListeningSessionID: UUID?
    private var conversationGeneration: UUID = UUID()
    private var pendingWakeMatch: WakeWordMatch?
    private var currentCommandTranscript: String = ""
    private var meetingTranscriptSegments: [String] = []
    private var meetingCurrentSegment: String = ""
    private var bargeInTriggered: Bool = false
    private var streamedAnySentenceThisTurn: Bool = false
    private var activeCommandLocale: Locale = Locale(identifier: "fr-FR")
    private var didAttemptEnglishRetryForCurrentTurn: Bool = false

    private var silenceTimerTask: Task<Void, Never>?
    private var inactivityTimerTask: Task<Void, Never>?
    private var standbyRolloverTask: Task<Void, Never>?
    private var activeFlowTask: Task<Void, Never>?

    init(
        settings: AppSettings? = nil,
        keychain: KeychainStoring = KeychainService.shared,
        audioSession: AudioSessionManaging? = nil,
        remoteCommands: RemoteCommandManaging? = nil,
        speechRecognition: SpeechRecognitionProviding? = nil,
        speechSynthesis: SpeechSynthesisProviding? = nil,
        aiService: AIServiceProviding = AIService(),
        photoLibrary: PhotoLibraryProviding = PhotoLibraryService(),
        cameraCapture: CameraCaptureProviding? = nil,
        metaGlasses: MetaGlassesProviding? = nil,
        fitbitService: FitbitProviding? = nil,
        locationService: LocationProviding? = nil,
        alarmService: AlarmTimerProviding? = nil,
        contactsService: ContactsAndActionsProviding? = nil,
        toolsExecutor: MayaToolsExecuting? = nil,
        soundCues: SoundCuePlaying? = nil,
        speakerRecognition: SpeakerRecognitionProviding = SpeakerRecognitionService(),
        terminateApp: (@MainActor () -> Void)? = nil,
        endOfUtteranceSilence: TimeInterval? = nil,
        spokenPointConfirmDelay: TimeInterval = 0.20,
        inactivityTimeout: TimeInterval = 10.0,
        standbyRolloverInterval: TimeInterval = 50.0
    ) {
        let resolvedSettings = settings ?? AppSettings()
        let resolvedAudio = audioSession ?? AudioSessionManager()
        let resolvedFitbit = fitbitService ?? FitbitService(keychain: keychain)
        let resolvedLocation = locationService ?? LocationService()
        let resolvedAlarm = alarmService ?? AlarmAndTimerService()
        let resolvedContacts = contactsService ?? ContactsAndActionsService()

        self.settings = resolvedSettings
        self.keychain = keychain
        self.audioSession = resolvedAudio
        self.remoteCommands = remoteCommands ?? RemoteCommandManager()
        self.speechRecognition = speechRecognition ?? SpeechRecognitionService()
        self.speechSynthesis = speechSynthesis ?? SpeechSynthesisService()
        self.aiService = aiService
        self.photoLibrary = photoLibrary
        self.cameraCapture = cameraCapture ?? CameraCaptureService()
        self.metaGlasses = metaGlasses ?? MetaGlassesService()
        self.fitbitService = resolvedFitbit
        self.locationService = resolvedLocation
        self.alarmService = resolvedAlarm
        self.contactsService = resolvedContacts
        self.toolsExecutor = toolsExecutor ?? MayaToolsExecutor(
            settings: resolvedSettings,
            locationService: resolvedLocation,
            calendarService: CalendarRemindersService(),
            alarmService: resolvedAlarm,
            contactsService: resolvedContacts,
            fitbitService: resolvedFitbit,
            audioRouteProvider: { resolvedAudio.currentRoute.summary }
        )
        self.soundCues = soundCues ?? SoundCueManager()
        self.speakerRecognition = speakerRecognition
        self.terminateApp = terminateApp ?? {
            UIApplication.shared.perform(NSSelectorFromString("suspend"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                exit(0)
            }
        }
        self.silenceOverrideForTests = endOfUtteranceSilence
        self.spokenPointConfirmDelay = spokenPointConfirmDelay
        self.inactivityTimeout = inactivityTimeout
        self.standbyRolloverInterval = standbyRolloverInterval

        self.audioRoute = self.audioSession.currentRoute
        self.glassesState = self.metaGlasses.connectionState

        if let executor = self.toolsExecutor as? MayaToolsExecutor {
            executor.activeConversationIDProvider = { [weak self] in
                self?.activeConversation?.id
            }
            executor.onActiveConversationDeleted = { [weak self] in
                self?.activeConversation = nil
            }
        }

        wireCallbacks()
    }

    func attachModelContext(_ context: ModelContext) {
        self.modelContext = context
        if let executor = toolsExecutor as? MayaToolsExecutor {
            executor.attachModelContext(context)
        }
    }

    func configureGlassesOnLaunch() {
        metaGlasses.configureIfAvailable()
        glassesState = metaGlasses.connectionState
    }

    func handleOpenURL(_ url: URL) async {
        await metaGlasses.handleOpenURL(url)
        glassesState = metaGlasses.connectionState
    }

    // MARK: - Public Controls (UI, Siri, Glasses Tap)

    /// Automatically enables continuous standby on app launch / foreground unless the user manually turned it OFF.
    func ensureAutoStandbyIfAllowed() async {
        guard !settings.standbyManuallyDisabled else { return }

        if !isStandbyEnabled {
            await activateStandby()
            return
        }

        if phase == .standby {
            try? audioSession.configureAndActivate()
            audioSession.startSilentKeepAlive()
            if activeListeningSessionID == nil {
                enterStandbyListening()
            }
        }
    }

    /// Enables standby mode ("Veille ON"): listens continuously for "Maya" and stays alive in background.
    func activateStandby() async {
        settings.standbyManuallyDisabled = false
        lastErrorMessage = nil
        let granted = await speechRecognition.requestPermissions()
        guard granted else {
            lastErrorMessage = SpeechRecognitionError.permissionDenied.errorDescription
            isStandbyEnabled = false
            phase = .idle
            return
        }

        do {
            try audioSession.configureAndActivate()
            audioSession.startSilentKeepAlive()
        } catch {
            lastErrorMessage = "Impossible d'activer la session audio : \(error.localizedDescription)"
            isStandbyEnabled = false
            phase = .idle
            return
        }

        isStandbyEnabled = true
        remoteCommands.activate(statusSubtitle: "En veille — dites « Maya »")
        if !phase.isConversationActive {
            enterStandbyListening()
        }
    }

    /// Disables standby and completely tears down mic, TTS, keep-alive and AVAudioSession (used by Veille OFF & Siri "Désactive Maya").
    func deactivateCompletely() {
        conversationGeneration = UUID()
        settings.standbyManuallyDisabled = true
        isStandbyEnabled = false
        cancelAllTasksAndStopListening()
        soundCues.stopThinkingPulse()
        speechSynthesis.stop()
        remoteCommands.deactivate()
        audioSession.deactivate()
        activeConversation = nil
        recognizedSpeaker = nil
        liveTranscript = ""
        pendingWakeMatch = nil
        currentCommandTranscript = ""
        phase = .idle
    }

    /// Toggles Veille ON / OFF from the home screen button.
    func toggleStandby() {
        if isStandbyEnabled {
            deactivateCompletely()
        } else {
            Task { @MainActor [weak self] in
                await self?.activateStandby()
            }
        }
    }

    /// Triggered by tapping the glasses temple (MPRemoteCommandCenter) or the big mic button.
    /// Starts a conversation immediately if idle/standby, or cuts the active conversation immediately.
    func toggleConversationFromTrigger() {
        if phase.isConversationActive {
            endConversationSilently()
            return
        }

        Task { @MainActor [weak self] in
            await self?.startManualConversation()
        }
    }

    /// Temporarily releases the microphone so the user can record a voiceprint in VoiceProfilesView.
    func suspendListeningForVoiceEnrollment() -> Bool {
        let wasStandby = isStandbyEnabled
        cancelAllTasksAndStopListening()
        soundCues.stopThinkingPulse()
        speechSynthesis.stop()
        try? audioSession.configureAndActivate()
        return wasStandby
    }

    /// Resumes continuous standby after recording a voiceprint.
    func resumeListeningAfterVoiceEnrollment(wasStandby: Bool) {
        guard wasStandby && isStandbyEnabled && !settings.standbyManuallyDisabled else { return }
        enterStandbyListening()
    }

    /// Updates personality mode immediately from the Home screen badge.
    func setPersonalityMode(_ mode: AssistantPersonalityMode) {
        settings.personalityMode = mode
    }

    /// Toggles spoken command language between French and English (or auto-detected).
    func switchCommandLanguage(_ language: SupportedSpokenLanguage) {
        detectedSpokenLanguage = language == .auto ? .french : language
        activeCommandLocale = language.speechLocale
        if phase == .listeningCommand {
            let gen = conversationGeneration
            beginCommandListening(generation: gen)
        } else if phase == .standby && isStandbyEnabled {
            enterStandbyListening()
        }
    }

    /// Submits a typed request from the always-available keyboard bar (library / silent mode).
    func submitKeyboardPrompt(_ rawText: String, silent: Bool? = nil) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let shouldBeSilent = silent ?? settings.keyboardSilentReplies
        lastErrorMessage = nil
        cancelAllTasksAndStopListening()
        soundCues.stopThinkingPulse()
        speechSynthesis.stop()

        if let detected = LanguageDetector.detectLanguage(in: trimmed),
           detected == .french || detected == .english {
            detectedSpokenLanguage = detected
            activeCommandLocale = detected.speechLocale
        }

        let generation = UUID()
        conversationGeneration = generation

        activeFlowTask = Task { @MainActor [weak self] in
            await self?.processUserUtterance(trimmed, generation: generation, silentReply: shouldBeSilent)
        }
    }

    /// Starts continuous meeting recording directly from the Home screen pill.
    func startMeetingRecordingFromUI() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastErrorMessage = nil
            let granted = await self.speechRecognition.requestPermissions()
            guard granted else {
                self.lastErrorMessage = SpeechRecognitionError.permissionDenied.errorDescription
                return
            }
            try? self.audioSession.configureAndActivate()
            if self.isStandbyEnabled { self.audioSession.startSilentKeepAlive() }
            self.cancelAllTasksAndStopListening()
            let gen = UUID()
            self.conversationGeneration = gen
            self.activeFlowTask = Task { @MainActor [weak self] in
                await self?.startMeetingRecordingMode(generation: gen)
            }
        }
    }

    /// Starts live bidirectional translation mode directly from the Home screen pill.
    func startLiveTranslationFromUI(
        source: SupportedSpokenLanguage? = nil,
        target: SupportedSpokenLanguage? = nil
    ) {
        let resolvedSource = source ?? SupportedSpokenLanguage(rawValue: settings.translationSourceLanguage) ?? .auto
        let resolvedTarget = target ?? SupportedSpokenLanguage(rawValue: settings.translationTargetLanguage) ?? .french
        settings.translationSourceLanguage = resolvedSource.rawValue
        settings.translationTargetLanguage = resolvedTarget.rawValue

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.lastErrorMessage = nil
            let granted = await self.speechRecognition.requestPermissions()
            guard granted else {
                self.lastErrorMessage = SpeechRecognitionError.permissionDenied.errorDescription
                return
            }
            try? self.audioSession.configureAndActivate()
            if self.isStandbyEnabled { self.audioSession.startSilentKeepAlive() }
            self.cancelAllTasksAndStopListening()
            let gen = UUID()
            self.conversationGeneration = gen
            self.activeFlowTask = Task { @MainActor [weak self] in
                await self?.startLiveTranslationMode(
                    source: resolvedSource,
                    target: resolvedTarget,
                    generation: gen
                )
            }
        }
    }

    /// Updates source/target language live while already in translation mode.
    func updateLiveTranslationLanguages(source: SupportedSpokenLanguage, target: SupportedSpokenLanguage) {
        settings.translationSourceLanguage = source.rawValue
        settings.translationTargetLanguage = target.rawValue
        guard case .liveTranslation = specialMode else { return }
        specialMode = .liveTranslation(source: source, target: target, detected: nil)
        let gen = conversationGeneration
        beginSpecialModeListening(generation: gen)
    }

    /// Tests the currently configured voice from Settings.
    func testCurrentVoice() {
        speechSynthesis.resetElevenLabsQuotaCooldown()
        let wasStandby = isStandbyEnabled && phase == .standby
        if wasStandby {
            cancelAllTasksAndStopListening()
        }
        let sample = "Bonjour\(settings.userFirstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " \(settings.userFirstName.trimmingCharacters(in: .whitespacesAndNewlines))"), je suis Maya, ton assistante vocale."

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? self.audioSession.configureAndActivate()
            await self.speakDirect(sample)
            if wasStandby && self.isStandbyEnabled && !self.phase.isConversationActive {
                self.enterStandbyListening()
            }
        }
    }

    // MARK: - Callback Wiring

    private func wireCallbacks() {
        audioSession.onRouteChanged = { [weak self] route in
            guard let self else { return }
            self.audioRoute = route
            if self.phase == .standby || self.phase == .listeningCommand {
                self.restartCurrentListeningAfterRouteChange()
            }
        }

        audioSession.onInterruptionEnded = { [weak self] in
            guard let self else { return }
            if self.isStandbyEnabled && !self.settings.standbyManuallyDisabled && !self.phase.isConversationActive {
                try? self.audioSession.configureAndActivate()
                self.audioSession.startSilentKeepAlive()
                self.enterStandbyListening()
            }
        }

        remoteCommands.onHardwareTrigger = { [weak self] in
            self?.toggleConversationFromTrigger()
        }

        metaGlasses.onStateChanged = { [weak self] state in
            self?.glassesState = state
        }
    }

    // MARK: - Standby Mode (Wake Word Detection)

    private func enterStandbyListening() {
        cancelTimersAndStopListening()
        pendingWakeMatch = nil
        currentCommandTranscript = ""
        liveTranscript = ""
        phase = .standby
        remoteCommands.updateNowPlaying(statusSubtitle: "En veille — dites « Maya »")

        do {
            let sessionID = try speechRecognition.startListening(
                locale: activeCommandLocale,
                onTranscript: { [weak self] sid, text, isFinal in
                    self?.handleStandbyTranscript(sessionID: sid, transcript: text, isFinal: isFinal)
                },
                onError: { [weak self] sid, error in
                    self?.handleStandbyError(sessionID: sid, error: error)
                }
            )
            activeListeningSessionID = sessionID
            scheduleStandbyRollover(for: sessionID)
        } catch {
            lastErrorMessage = error.localizedDescription
            if isStandbyEnabled && !settings.standbyManuallyDisabled {
                // Keep continuous standby alive and retry automatically after transient audio/ASR hiccups.
                phase = .standby
                scheduleStandbyRestart(delay: 1.5)
            } else {
                phase = .idle
                isStandbyEnabled = false
            }
        }
    }

    private func handleStandbyTranscript(sessionID: UUID, transcript: String, isFinal: Bool) {
        guard activeListeningSessionID == sessionID, phase == .standby else { return }

        liveTranscript = transcript

        guard let match = WakeWordDetector.detect(in: transcript) else {
            return
        }

        // Fast submission when the user says "point" or a direct shutdown phrase after "Maya".
        if match.hasPrompt {
            let pointResult = EndOfSpeechDetector.detectSpokenPoint(in: match.remainingPrompt)
            if pointResult.triggered {
                pendingWakeMatch = WakeWordMatch(
                    matchedToken: match.matchedToken,
                    remainingPrompt: pointResult.cleanedText
                )
                liveTranscript = pointResult.cleanedText
                if isFinal || spokenPointConfirmDelay <= 0 {
                    commitPendingWakeWord()
                } else {
                    scheduleStandbyWakeSilenceTimer(for: sessionID, delay: spokenPointConfirmDelay)
                }
                return
            }

            if IntentClassifier.isShutdownPhrase(match.remainingPrompt) {
                pendingWakeMatch = match
                if isFinal || spokenPointConfirmDelay <= 0 {
                    commitPendingWakeWord()
                } else {
                    scheduleStandbyWakeSilenceTimer(for: sessionID, delay: spokenPointConfirmDelay)
                }
                return
            }
        }

        pendingWakeMatch = match

        if isFinal {
            commitPendingWakeWord()
        } else {
            scheduleStandbyWakeSilenceTimer(for: sessionID, delay: effectiveEndOfUtteranceSilence)
        }
    }

    private func handleStandbyError(sessionID: UUID, error: Error) {
        guard activeListeningSessionID == sessionID, phase == .standby else { return }

        // If we already detected the wake word before the recognizer ended, honor it immediately.
        if pendingWakeMatch != nil {
            commitPendingWakeWord()
            return
        }

        // Apple's speech recognizer terminates tasks periodically (~60s or silence). Restart transparently.
        guard isStandbyEnabled else { return }
        scheduleStandbyRestart(delay: 0.35)
    }

    private func scheduleStandbyWakeSilenceTimer(for sessionID: UUID, delay: TimeInterval) {
        silenceTimerTask?.cancel()
        let delayNanos = UInt64(delay * 1_000_000_000)
        silenceTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanos)
            guard !Task.isCancelled, let self else { return }
            guard self.activeListeningSessionID == sessionID, self.phase == .standby else { return }
            self.commitPendingWakeWord()
        }
    }

    private func scheduleStandbyRollover(for sessionID: UUID) {
        standbyRolloverTask?.cancel()
        let delayNanos = UInt64(standbyRolloverInterval * 1_000_000_000)
        standbyRolloverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanos)
            guard !Task.isCancelled, let self else { return }
            guard self.activeListeningSessionID == sessionID,
                  self.phase == .standby,
                  self.pendingWakeMatch == nil,
                  self.isStandbyEnabled else { return }
            self.enterStandbyListening()
        }
    }

    private func scheduleStandbyRestart(delay: TimeInterval) {
        standbyRolloverTask?.cancel()
        let delayNanos = UInt64(delay * 1_000_000_000)
        standbyRolloverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanos)
            guard !Task.isCancelled, let self else { return }
            guard self.isStandbyEnabled, self.phase == .standby else { return }
            self.enterStandbyListening()
        }
    }

    private func commitPendingWakeWord() {
        guard let match = pendingWakeMatch else { return }
        pendingWakeMatch = nil
        identifyCurrentSpeakerFromRecentAudio(resetIfUnmatched: true)
        cancelTimersAndStopListening()

        let generation = UUID()
        conversationGeneration = generation
        activeConversation = nil

        if match.hasPrompt {
            activeFlowTask?.cancel()
            activeFlowTask = Task { @MainActor [weak self] in
                await self?.processUserUtterance(match.remainingPrompt, generation: generation)
            }
        } else {
            activeFlowTask?.cancel()
            activeFlowTask = Task { @MainActor [weak self] in
                await self?.greetAndListen(generation: generation)
            }
        }
    }

    // MARK: - Manual Conversation Start (Temple Tap / Big Mic Button)

    private func startManualConversation() async {
        lastErrorMessage = nil
        let granted = await speechRecognition.requestPermissions()
        guard granted else {
            lastErrorMessage = SpeechRecognitionError.permissionDenied.errorDescription
            return
        }

        do {
            try audioSession.configureAndActivate()
            if isStandbyEnabled {
                audioSession.startSilentKeepAlive()
            }
        } catch {
            lastErrorMessage = "Session audio indisponible : \(error.localizedDescription)"
            return
        }

        cancelAllTasksAndStopListening()
        let generation = UUID()
        conversationGeneration = generation
        activeConversation = nil

        activeFlowTask = Task { @MainActor [weak self] in
            await self?.greetAndListen(generation: generation)
        }
    }

    private func greetAndListen(generation: UUID) async {
        guard conversationGeneration == generation else { return }
        phase = .speaking
        liveTranscript = settings.greetingPrompt
        remoteCommands.updateNowPlaying(statusSubtitle: "Maya parle…")

        await speakDirect(settings.greetingPrompt)

        guard !Task.isCancelled, conversationGeneration == generation else { return }
        beginCommandListening(generation: generation)
    }

    // MARK: - Active Command Listening (fast silence / 10s inactivity timeout)

    private func beginCommandListening(generation: UUID) {
        guard conversationGeneration == generation else { return }

        cancelTimersAndStopListening()
        currentCommandTranscript = ""
        didAttemptEnglishRetryForCurrentTurn = false
        liveTranscript = ""
        phase = .listeningCommand
        remoteCommands.updateNowPlaying(statusSubtitle: "À l'écoute…")

        do {
            let sessionID = try speechRecognition.startListening(
                locale: activeCommandLocale,
                onTranscript: { [weak self] sid, text, isFinal in
                    self?.handleCommandTranscript(
                        sessionID: sid,
                        generation: generation,
                        transcript: text,
                        isFinal: isFinal
                    )
                },
                onError: { [weak self] sid, error in
                    self?.handleCommandError(sessionID: sid, generation: generation, error: error)
                }
            )
            activeListeningSessionID = sessionID
            scheduleInactivityTimeout(for: sessionID, generation: generation)
        } catch {
            lastErrorMessage = error.localizedDescription
            endConversationSilently()
        }
    }

    private func handleCommandTranscript(
        sessionID: UUID,
        generation: UUID,
        transcript: String,
        isFinal: Bool
    ) {
        guard activeListeningSessionID == sessionID,
              conversationGeneration == generation,
              phase == .listeningCommand else { return }

        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // User spoke: cancel 10-second inactivity timeout and reset 1.8s end-of-sentence timer.
        inactivityTimerTask?.cancel()
        inactivityTimerTask = nil

        // Fast submission when the user ends their sentence with spoken "point".
        let pointResult = EndOfSpeechDetector.detectSpokenPoint(in: trimmed)
        if pointResult.triggered {
            currentCommandTranscript = pointResult.cleanedText
            liveTranscript = pointResult.cleanedText
            if isFinal || spokenPointConfirmDelay <= 0 {
                commitCommandTranscript(generation: generation)
            } else {
                scheduleCommandSilenceTimer(
                    for: sessionID,
                    generation: generation,
                    delay: spokenPointConfirmDelay
                )
            }
            return
        }

        currentCommandTranscript = trimmed
        liveTranscript = trimmed

        // Automatically detect French vs English spoken language on commands and switch locale dynamically.
        if let detected = LanguageDetector.detectLanguage(in: trimmed),
           detected == .french || detected == .english {
            detectedSpokenLanguage = detected
            if detected == .english && activeCommandLocale.identifier.lowercased().hasPrefix("fr") {
                activeCommandLocale = Locale(identifier: "en-US")
                if !didAttemptEnglishRetryForCurrentTurn && trimmed.count <= 26 {
                    didAttemptEnglishRetryForCurrentTurn = true
                }
            } else if detected == .french && activeCommandLocale.identifier.lowercased().hasPrefix("en") {
                activeCommandLocale = Locale(identifier: "fr-FR")
            }
        }

        if isFinal {
            commitCommandTranscript(generation: generation)
        } else {
            scheduleCommandSilenceTimer(
                for: sessionID,
                generation: generation,
                delay: effectiveEndOfUtteranceSilence
            )
        }
    }

    private func handleCommandError(sessionID: UUID, generation: UUID, error: Error) {
        guard activeListeningSessionID == sessionID,
              conversationGeneration == generation,
              phase == .listeningCommand else { return }

        if !currentCommandTranscript.isEmpty {
            commitCommandTranscript(generation: generation)
        } else {
            endConversationSilently()
        }
    }

    private func scheduleInactivityTimeout(for sessionID: UUID, generation: UUID) {
        inactivityTimerTask?.cancel()
        let delayNanos = UInt64(inactivityTimeout * 1_000_000_000)
        inactivityTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanos)
            guard !Task.isCancelled, let self else { return }
            guard self.activeListeningSessionID == sessionID,
                  self.conversationGeneration == generation,
                  self.phase == .listeningCommand,
                  self.currentCommandTranscript.isEmpty else { return }
            // Silent close after 10s of silence — user must say "Maya" again.
            self.endConversationSilently()
        }
    }

    private func scheduleCommandSilenceTimer(
        for sessionID: UUID,
        generation: UUID,
        delay: TimeInterval
    ) {
        silenceTimerTask?.cancel()
        let delayNanos = UInt64(delay * 1_000_000_000)
        silenceTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayNanos)
            guard !Task.isCancelled, let self else { return }
            guard self.activeListeningSessionID == sessionID,
                  self.conversationGeneration == generation,
                  self.phase == .listeningCommand else { return }
            self.commitCommandTranscript(generation: generation)
        }
    }

    private func commitCommandTranscript(generation: UUID) {
        let finalPrompt = currentCommandTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        currentCommandTranscript = ""
        identifyCurrentSpeakerFromRecentAudio(resetIfUnmatched: false)
        cancelTimersAndStopListening()

        guard !finalPrompt.isEmpty else {
            endConversationSilently()
            return
        }

        activeFlowTask?.cancel()
        activeFlowTask = Task { @MainActor [weak self] in
            await self?.processUserUtterance(finalPrompt, generation: generation)
        }
    }

    // MARK: - Utterance Processing, Photo Commands, AI & TTS Loop

    private func processUserUtterance(
        _ rawText: String,
        generation: UUID,
        silentReply: Bool = false
    ) async {
        guard !Task.isCancelled, conversationGeneration == generation else { return }

        if let detected = LanguageDetector.detectLanguage(in: rawText),
           detected == .french || detected == .english {
            detectedSpokenLanguage = detected
            activeCommandLocale = detected.speechLocale
        }

        let intent = IntentClassifier.classify(rawText)

        switch intent {
        case .shutdownApp:
            soundCues.stopThinkingPulse()
            phase = .speaking
            liveTranscript = "À bientôt."
            remoteCommands.updateNowPlaying(statusSubtitle: "Extinction de Maya…")
            if !silentReply {
                await speakDirect("À bientôt.")
            }
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            shutdownApplicationCleanly()
            return

        case .closeConversation:
            if settings.soundCuesEnabled && !silentReply {
                soundCues.playPauseCue()
            }
            endConversationSilently()
            return

        case .stopSpecialMode:
            await stopActiveSpecialModeAndSummarize(generation: generation)
            return

        case .switchPersonalityMode(let newMode):
            settings.personalityMode = newMode
            let confirm = "Mode \(newMode.displayName) activé."
            liveTranscript = confirm
            if !silentReply {
                phase = .speaking
                await speakDirect(confirm)
            }
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            endConversationSilently()
            return

        case .startLiveTranslation(let sourceLanguage, let targetLanguage):
            settings.translationSourceLanguage = sourceLanguage.rawValue
            settings.translationTargetLanguage = targetLanguage.rawValue
            await startLiveTranslationMode(source: sourceLanguage, target: targetLanguage, generation: generation)
            return

        case .startMeetingRecording:
            await startMeetingRecordingMode(generation: generation)
            return

        case .morningBriefing:
            if settings.soundCuesEnabled && !silentReply {
                soundCues.playEndOfSpeechTum()
            }
            let briefingPrompt = """
            Fais-moi mon briefing du matin personnalisé : utilise `get_current_location` puis `web_search` pour la météo du jour et 2 actualités majeures, `get_calendar_events` (aujourd'hui), `get_reminders`, et `get_fitbit_health` (today) si connecté. Résume le tout à l'oral de façon claire et fluide en 4 à 5 phrases maximum.
            """
            await sendPromptToAI(prompt: briefingPrompt, displayTitle: "Briefing du matin", imageJPEGData: nil, generation: generation, silentReply: silentReply)
            return

        case .saveCarSpot(let prompt):
            await handleSaveCarSpot(prompt: prompt, generation: generation)
            return

        case .findCarSpot:
            await handleFindCarSpot(generation: generation)
            return

        case .mealPhotoCapture(let prompt):
            await handleMealPhotoCapture(prompt: prompt, generation: generation)
            return

        case .ocrPhotoRead(let prompt):
            await handleOCRPhotoRead(prompt: prompt, generation: generation)
            return

        case .takeAndSavePhoto(let prompt):
            if settings.soundCuesEnabled && !silentReply {
                soundCues.playEndOfSpeechTum()
            }
            phase = .capturingPhoto
            liveTranscript = prompt
            lastErrorMessage = nil
            remoteCommands.updateNowPlaying(statusSubtitle: "Prise de photo…")

            do {
                let jpegData: Data
                switch settings.photoSource {
                case .iphoneCamera:
                    jpegData = try await cameraCapture.captureRearPhotoJPEG()
                case .metaGlasses:
                    jpegData = try await metaGlasses.capturePhotoJPEG()
                }
                guard !Task.isCancelled, conversationGeneration == generation else { return }

                try await photoLibrary.savePhotoToLibrary(jpegData)
                guard !Task.isCancelled, conversationGeneration == generation else { return }

                let confirmation = "Photo enregistrée dans ta galerie."
                let conversation = ensureActiveConversation(initialPrompt: prompt)
                appendMessage(role: .user, content: prompt, imageData: jpegData, to: conversation)
                appendMessage(role: .assistant, content: confirmation, imageData: nil, to: conversation)

                liveTranscript = confirmation
                if !silentReply {
                    phase = .speaking
                    remoteCommands.updateNowPlaying(statusSubtitle: "Maya parle…")
                    await speakDirect(confirmation)
                }
                guard !Task.isCancelled, conversationGeneration == generation else { return }

                endConversationSilently()
            } catch {
                guard !Task.isCancelled, conversationGeneration == generation else { return }
                let message = error.localizedDescription
                lastErrorMessage = message
                await speakErrorAndContinue(message, generation: generation, silentReply: silentReply)
            }

        case .photoQuestion(let command, let prompt):
            if settings.soundCuesEnabled && !silentReply {
                soundCues.playEndOfSpeechTum()
                soundCues.startThinkingPulse()
            }
            phase = .capturingPhoto
            liveTranscript = prompt
            remoteCommands.updateNowPlaying(statusSubtitle: "Capture photo…")

            do {
                let jpegData: Data
                switch command {
                case .lastGalleryPhoto:
                    jpegData = try await photoLibrary.fetchLatestPhotoJPEG()
                case .liveCamera:
                    switch settings.photoSource {
                    case .iphoneCamera:
                        jpegData = try await cameraCapture.captureRearPhotoJPEG()
                    case .metaGlasses:
                        jpegData = try await metaGlasses.capturePhotoJPEG()
                    }
                    // Always save newly taken photos to the iPhone Photos gallery.
                    try? await photoLibrary.savePhotoToLibrary(jpegData)
                }
                guard !Task.isCancelled, conversationGeneration == generation else {
                    soundCues.stopThinkingPulse()
                    return
                }
                await sendPromptToAI(prompt: prompt, imageJPEGData: jpegData, generation: generation, silentReply: silentReply)
            } catch {
                soundCues.stopThinkingPulse()
                guard !Task.isCancelled, conversationGeneration == generation else { return }
                let message = error.localizedDescription
                lastErrorMessage = message
                await speakErrorAndContinue(message, generation: generation, silentReply: silentReply)
            }

        case .textQuestion(let prompt):
            guard !prompt.isEmpty else {
                endConversationSilently()
                return
            }
            if settings.soundCuesEnabled && !silentReply {
                soundCues.playEndOfSpeechTum()
            }
            await sendPromptToAI(prompt: prompt, imageJPEGData: nil, generation: generation, silentReply: silentReply)
        }
    }

    private func sendPromptToAI(
        prompt: String,
        displayTitle: String? = nil,
        imageJPEGData: Data?,
        generation: UUID,
        silentReply: Bool = false
    ) async {
        guard !Task.isCancelled, conversationGeneration == generation else { return }

        phase = .thinking
        liveTranscript = displayTitle ?? prompt
        lastErrorMessage = nil
        isOfflineFallbackActive = false
        remoteCommands.updateNowPlaying(statusSubtitle: "Maya réfléchit…")
        if settings.soundCuesEnabled && !silentReply {
            soundCues.startThinkingPulse()
        }

        let conversation = ensureActiveConversation(initialPrompt: displayTitle ?? prompt)
        appendMessage(role: .user, content: prompt, imageData: imageJPEGData, to: conversation)

        let history: [AIChatTurn] = conversation.sortedMessages.map { msg in
            AIChatTurn(role: msg.role, text: msg.content, imageJPEGData: msg.imageData)
        }

        let apiKey = keychain.load(.vertexAPIKey) ?? ""
        let memoryContext = toolsExecutor.buildMemoryContextSummary(
            excludingConversationID: conversation.id,
            activeSpeaker: recognizedSpeaker
        )

        let config = AIRequestConfig(
            model: settings.vertexModel,
            fallbackEnabled: settings.vertexFallbackEnabled,
            fallbackModel: settings.vertexFallbackModel,
            apiKey: apiKey,
            userFirstName: settings.userFirstName,
            webSearchEnabled: settings.webSearchEnabled,
            toolsEnabled: true,
            memoryContext: memoryContext,
            personalityMode: settings.personalityMode
        )

        do {
            activeToolLabel = nil

            // Fast streaming path for pure conversational questions that don't require external tools
            if !silentReply,
               settings.streamingVoiceEnabled,
               imageJPEGData == nil,
               Self.shouldUseFastStreaming(for: prompt),
               !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                streamedAnySentenceThisTurn = false
                bargeInTriggered = false
                do {
                    let streamed = try await aiService.streamDirectReply(
                        history: history,
                        config: config,
                        onSentence: { [weak self] sentence in
                            await self?.handleStreamedSentence(sentence, generation: generation)
                        }
                    )
                    soundCues.stopThinkingPulse()
                    guard !Task.isCancelled, conversationGeneration == generation else { return }
                    if let activeConv = activeConversation {
                        appendMessage(role: .assistant, content: streamed.text, imageData: nil, to: activeConv)
                    }
                    if bargeInTriggered {
                        bargeInTriggered = false
                        endConversationSilently()
                        return
                    }
                    if !TextProcessing.endsWithQuestion(streamed.text) {
                        let interrupted = await speakWithOptionalBargeIn("Tu veux répondre ?", generation: generation)
                        guard !Task.isCancelled, conversationGeneration == generation else { return }
                        if interrupted {
                            bargeInTriggered = false
                            endConversationSilently()
                            return
                        }
                    }
                    beginCommandListening(generation: generation)
                    return
                } catch {
                    if streamedAnySentenceThisTurn || OfflineAssistantResponder.isNetworkOfflineError(error) {
                        throw error
                    }
                    // Transparently fall back to standard full tool-calling path below
                }
            }

            let result = try await aiService.generateReply(
                history: history,
                config: config,
                toolExecutor: { [weak self] call in
                    guard let self else { return "Session annulée." }
                    return await self.executeToolOnMainActor(call)
                },
                onToolActivity: { [weak self] label in
                    Task { @MainActor [weak self] in
                        self?.activeToolLabel = label
                        self?.remoteCommands.updateNowPlaying(statusSubtitle: label)
                    }
                }
            )
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }

            if let activeConv = activeConversation {
                appendMessage(role: .assistant, content: result.text, imageData: nil, to: activeConv)
            }

            if silentReply {
                liveTranscript = result.text
                if isStandbyEnabled {
                    enterStandbyListening()
                    liveTranscript = result.text
                } else {
                    phase = .idle
                }
                return
            }

            phase = .speaking
            liveTranscript = result.text
            remoteCommands.updateNowPlaying(statusSubtitle: "Maya parle…")

            let interruptedMain = await speakWithOptionalBargeIn(result.text, generation: generation)
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            if interruptedMain {
                bargeInTriggered = false
                endConversationSilently()
                return
            }

            // If the AI did NOT end with a question, ask "Tu veux répondre ?" before listening.
            if !TextProcessing.endsWithQuestion(result.text) {
                let interruptedFollowUp = await speakWithOptionalBargeIn("Tu veux répondre ?", generation: generation)
                guard !Task.isCancelled, conversationGeneration == generation else { return }
                if interruptedFollowUp {
                    bargeInTriggered = false
                    endConversationSilently()
                    return
                }
            }

            beginCommandListening(generation: generation)
        } catch {
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }

            // Automatic Offline Fallback Mode (airplane mode, metro, no internet)
            if OfflineAssistantResponder.isNetworkOfflineError(error) {
                isOfflineFallbackActive = true
                let offlineReply = await OfflineAssistantResponder.answerOffline(
                    prompt: prompt,
                    modelContext: modelContext,
                    contactsService: contactsService,
                    alarmService: alarmService,
                    audioRoute: audioRoute.summary,
                    dailyWaterGoal: settings.dailyWaterGoal
                )
                if let activeConv = activeConversation {
                    appendMessage(role: .assistant, content: offlineReply, imageData: nil, to: activeConv)
                }
                liveTranscript = offlineReply
                if silentReply {
                    if isStandbyEnabled {
                        enterStandbyListening()
                        liveTranscript = offlineReply
                    } else {
                        phase = .idle
                    }
                    return
                }
                phase = .speaking
                let interrupted = await speakWithOptionalBargeIn(offlineReply, generation: generation)
                guard !Task.isCancelled, conversationGeneration == generation else { return }
                if interrupted {
                    endConversationSilently()
                } else {
                    beginCommandListening(generation: generation)
                }
                return
            }

            let message = error.localizedDescription
            lastErrorMessage = message
            await speakErrorAndContinue(message, generation: generation, silentReply: silentReply)
        }
    }

    // MARK: - v4.0 Dedicated Workflows (Meals, OCR, Parking, Live Translation, Meeting Recorder, Barge-In)

    /// Public helper allowing MealsAndHealthView to analyze a user-selected/captured meal photo directly.
    func analyzeAndSaveMealFromImageData(_ rawImageData: Data) async throws -> MealEntry {
        let jpeg = ImageResizer.resizeDataToJPEG(rawImageData) ?? rawImageData
        let apiKey = keychain.load(.vertexAPIKey) ?? ""
        let config = AIRequestConfig(
            model: settings.vertexModel,
            fallbackEnabled: settings.vertexFallbackEnabled,
            fallbackModel: settings.vertexFallbackModel,
            apiKey: apiKey,
            userFirstName: settings.userFirstName,
            webSearchEnabled: false,
            toolsEnabled: false,
            personalityMode: settings.personalityMode
        )
        let parsed = try await aiService.analyzeMealPhoto(
            imageJPEGData: jpeg,
            prompt: "Analyse ce repas et estime calories et macros.",
            config: config
        )
        let meal = MealEntry(
            name: parsed.name,
            mealType: parsed.mealType,
            calories: parsed.calories,
            proteinGrams: parsed.proteinGrams,
            carbsGrams: parsed.carbsGrams,
            fatGrams: parsed.fatGrams,
            ingredientsSummary: parsed.ingredientsSummary,
            imageData: jpeg
        )
        modelContext?.insert(meal)
        try? modelContext?.save()
        return meal
    }

    private func handleMealPhotoCapture(prompt: String, generation: UUID) async {
        if settings.soundCuesEnabled {
            soundCues.playEndOfSpeechTum()
            soundCues.startThinkingPulse()
        }
        phase = .capturingPhoto
        liveTranscript = prompt
        activeToolLabel = "Analyse nutritionnelle du repas…"
        remoteCommands.updateNowPlaying(statusSubtitle: "Analyse du repas…")

        do {
            let jpegData = try await capturePhotoFromActiveSource()
            try? await photoLibrary.savePhotoToLibrary(jpegData)
            guard !Task.isCancelled, conversationGeneration == generation else {
                soundCues.stopThinkingPulse()
                return
            }

            phase = .thinking
            let apiKey = keychain.load(.vertexAPIKey) ?? ""
            let config = AIRequestConfig(
                model: settings.vertexModel,
                fallbackEnabled: settings.vertexFallbackEnabled,
                fallbackModel: settings.vertexFallbackModel,
                apiKey: apiKey,
                userFirstName: settings.userFirstName,
                webSearchEnabled: false,
                toolsEnabled: false,
                personalityMode: settings.personalityMode
            )
            let parsed = try await aiService.analyzeMealPhoto(
                imageJPEGData: jpegData,
                prompt: prompt,
                config: config
            )
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }

            let meal = MealEntry(
                name: parsed.name,
                mealType: parsed.mealType,
                calories: parsed.calories,
                proteinGrams: parsed.proteinGrams,
                carbsGrams: parsed.carbsGrams,
                fatGrams: parsed.fatGrams,
                ingredientsSummary: parsed.ingredientsSummary,
                imageData: jpegData
            )
            modelContext?.insert(meal)

            let conversation = ensureActiveConversation(initialPrompt: parsed.name)
            appendMessage(role: .user, content: prompt, imageData: jpegData, to: conversation)
            appendMessage(role: .assistant, content: parsed.spokenSummary, imageData: nil, to: conversation)

            phase = .speaking
            liveTranscript = parsed.spokenSummary
            await speakDirect(parsed.spokenSummary)
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            endConversationSilently()
        } catch {
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            let message = error.localizedDescription
            lastErrorMessage = message
            await speakErrorAndContinue(message, generation: generation)
        }
    }

    private func handleOCRPhotoRead(prompt: String, generation: UUID) async {
        if settings.soundCuesEnabled {
            soundCues.playEndOfSpeechTum()
            soundCues.startThinkingPulse()
        }
        phase = .capturingPhoto
        liveTranscript = prompt
        activeToolLabel = "Lecture OCR…"
        remoteCommands.updateNowPlaying(statusSubtitle: "Lecture du texte…")

        do {
            let jpegData = try await capturePhotoFromActiveSource()
            try? await photoLibrary.savePhotoToLibrary(jpegData)
            guard !Task.isCancelled, conversationGeneration == generation else {
                soundCues.stopThinkingPulse()
                return
            }
            let ocrPrompt = "\(prompt). Lis le texte visible et résume clairement à l'oral les informations clés (prix, allergènes, dates ou consignes importantes)."
            await sendPromptToAI(prompt: ocrPrompt, displayTitle: prompt, imageJPEGData: jpegData, generation: generation)
        } catch {
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            let message = error.localizedDescription
            lastErrorMessage = message
            await speakErrorAndContinue(message, generation: generation)
        }
    }

    private func handleSaveCarSpot(prompt: String, generation: UUID) async {
        if settings.soundCuesEnabled {
            soundCues.playEndOfSpeechTum()
            soundCues.startThinkingPulse()
        }
        phase = .capturingPhoto
        liveTranscript = prompt
        activeToolLabel = "Enregistrement parking + GPS…"

        do {
            let photoData = try? await capturePhotoFromActiveSource()
            if let photoData {
                try? await photoLibrary.savePhotoToLibrary(photoData)
            }
            let location = try await locationService.fetchCurrentLocation()
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }

            let spot = SavedSpot(
                label: "Voiture",
                address: location.formattedAddress,
                latitude: location.latitude,
                longitude: location.longitude,
                notes: prompt,
                imageData: photoData
            )
            modelContext?.insert(spot)
            try? modelContext?.save()

            let reply = "Place de parking enregistrée à \(location.formattedAddress)."
            let conversation = ensureActiveConversation(initialPrompt: "Parking voiture")
            appendMessage(role: .user, content: prompt, imageData: photoData, to: conversation)
            appendMessage(role: .assistant, content: reply, imageData: nil, to: conversation)

            phase = .speaking
            liveTranscript = reply
            await speakDirect(reply)
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            endConversationSilently()
        } catch {
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            let message = error.localizedDescription
            lastErrorMessage = message
            await speakErrorAndContinue(message, generation: generation)
        }
    }

    private func handleFindCarSpot(generation: UUID) async {
        let spots = (try? modelContext?.fetch(FetchDescriptor<SavedSpot>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
        let reply: String
        if let latest = spots.first {
            _ = await contactsService.openWalkingDirections(
                latitude: latest.latitude,
                longitude: latest.longitude,
                label: latest.label
            )
            reply = "Ta voiture est garée à \(latest.address). J'ouvre l'itinéraire piéton dans Plans."
        } else {
            reply = "Aucune place de parking enregistrée. Dis « Maya, retiens où j'ai garé ma voiture » quand tu te gares."
        }

        phase = .speaking
        liveTranscript = reply
        await speakDirect(reply)
        guard !Task.isCancelled, conversationGeneration == generation else { return }
        endConversationSilently()
    }

    // MARK: - Live Ear Translation Mode (Native English ASR + Gemini Audio Multimodal)

    private func startLiveTranslationMode(
        source: SupportedSpokenLanguage,
        target: SupportedSpokenLanguage,
        generation: UUID
    ) async {
        specialMode = .liveTranslation(source: source, target: target, detected: nil)
        let label = source == .auto
            ? "automatique vers \(target.displayName)"
            : "\(source.displayName) vers \(target.displayName)"
        let intro = "Mode traducteur \(label) activé. Parle ou fais écouter, dis « quitte le mode traducteur » pour arrêter."
        phase = .speaking
        liveTranscript = intro
        remoteCommands.updateNowPlaying(statusSubtitle: "Traducteur \(source.shortCode) → \(target.shortCode)")
        await speakDirect(intro)
        guard !Task.isCancelled, conversationGeneration == generation else { return }
        beginSpecialModeListening(generation: generation)
    }

    // MARK: - Continuous Meeting / Lecture Recorder

    private func startMeetingRecordingMode(generation: UUID) async {
        meetingTranscriptSegments = []
        meetingCurrentSegment = ""
        specialMode = .meetingRecording(startedAt: Date())
        let intro = "Enregistrement de la réunion démarré. Dis « Maya, termine la réunion » ou appuie sur Terminer pour obtenir le résumé."
        phase = .speaking
        liveTranscript = intro
        remoteCommands.updateNowPlaying(statusSubtitle: "Enregistrement réunion…")
        await speakDirect(intro)
        guard !Task.isCancelled, conversationGeneration == generation else { return }
        beginSpecialModeListening(generation: generation)
    }

    /// Callable directly from the HomeView pill button to stop Translation or finish & summarize Meeting Recording.
    func stopSpecialModeFromUI() {
        let gen = conversationGeneration
        activeFlowTask?.cancel()
        activeFlowTask = Task { @MainActor [weak self] in
            await self?.stopActiveSpecialModeAndSummarize(generation: gen)
        }
    }

    private func stopActiveSpecialModeAndSummarize(generation: UUID) async {
        let current = specialMode
        cancelTimersAndStopListening()
        soundCues.stopThinkingPulse()

        switch current {
        case .none:
            endConversationSilently()

        case .liveTranslation:
            specialMode = .none
            let bye = "Mode traducteur désactivé."
            phase = .speaking
            liveTranscript = bye
            await speakDirect(bye)
            endConversationSilently()

        case .meetingRecording:
            if !meetingCurrentSegment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                meetingTranscriptSegments.append(meetingCurrentSegment)
                meetingCurrentSegment = ""
            }
            let fullTranscript = meetingTranscriptSegments.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            specialMode = .none
            meetingTranscriptSegments = []

            guard !fullTranscript.isEmpty else {
                let emptyMsg = "Enregistrement terminé, aucune parole détectée."
                phase = .speaking
                liveTranscript = emptyMsg
                await speakDirect(emptyMsg)
                endConversationSilently()
                return
            }

            phase = .thinking
            activeToolLabel = "Synthèse de la réunion…"
            if settings.soundCuesEnabled { soundCues.startThinkingPulse() }

            do {
                let apiKey = keychain.load(.vertexAPIKey) ?? ""
                let config = AIRequestConfig(
                    model: settings.vertexModel,
                    fallbackEnabled: settings.vertexFallbackEnabled,
                    fallbackModel: settings.vertexFallbackModel,
                    apiKey: apiKey,
                    userFirstName: settings.userFirstName,
                    webSearchEnabled: false,
                    toolsEnabled: false,
                    personalityMode: settings.personalityMode
                )
                let summary = try await aiService.summarizeMeetingTranscript(transcript: fullTranscript, config: config)
                soundCues.stopThinkingPulse()
                activeToolLabel = nil

                let note = MayaNote(title: summary.title, body: summary.fullNote)
                modelContext?.insert(note)
                try? modelContext?.save()

                phase = .speaking
                liveTranscript = summary.spokenBrief
                await speakDirect(summary.spokenBrief)
                endConversationSilently()
            } catch {
                soundCues.stopThinkingPulse()
                activeToolLabel = nil
                // Even if offline or API fails, save raw transcript into Notes so nothing is lost!
                let fallbackNote = MayaNote(title: "Transcription réunion", body: fullTranscript)
                modelContext?.insert(fallbackNote)
                try? modelContext?.save()
                await speakErrorAndContinue("Transcription brute enregistrée dans tes notes.", generation: generation)
            }
        }
    }

    private func beginSpecialModeListening(generation: UUID) {
        guard conversationGeneration == generation, specialMode.isActive else { return }
        cancelTimersAndStopListening()
        currentCommandTranscript = ""
        phase = .listeningCommand

        let listenLocale: Locale
        switch specialMode {
        case .liveTranslation(let source, let target, _):
            if source == .auto {
                // When auto-translating to French, default ASR to en-US so English speech is decoded crisply;
                // Gemini multimodal also hears the raw WAV directly for any other language (including French).
                listenLocale = target == .french ? Locale(identifier: "en-US") : Locale(identifier: "fr-FR")
            } else {
                listenLocale = source.speechLocale
            }
        case .meetingRecording:
            listenLocale = activeCommandLocale
        case .none:
            listenLocale = Locale(identifier: "fr-FR")
        }

        do {
            let sessionID = try speechRecognition.startListening(
                locale: listenLocale,
                onTranscript: { [weak self] sid, text, isFinal in
                    self?.handleSpecialModeTranscript(sessionID: sid, generation: generation, transcript: text, isFinal: isFinal)
                },
                onError: { [weak self] sid, _ in
                    self?.handleSpecialModeError(sessionID: sid, generation: generation)
                }
            )
            activeListeningSessionID = sessionID
        } catch {
            specialMode = .none
            endConversationSilently()
        }
    }

    private func handleSpecialModeTranscript(sessionID: UUID, generation: UUID, transcript: String, isFinal: Bool) {
        guard activeListeningSessionID == sessionID,
              conversationGeneration == generation,
              specialMode.isActive else { return }

        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        liveTranscript = trimmed

        if IntentClassifier.isStopSpecialModePhrase(trimmed) || IntentClassifier.isShutdownPhrase(trimmed) {
            activeFlowTask?.cancel()
            activeFlowTask = Task { @MainActor [weak self] in
                await self?.stopActiveSpecialModeAndSummarize(generation: generation)
            }
            return
        }

        switch specialMode {
        case .meetingRecording:
            meetingCurrentSegment = trimmed
            if isFinal {
                meetingTranscriptSegments.append(trimmed)
                meetingCurrentSegment = ""
                beginSpecialModeListening(generation: generation)
            }

        case .liveTranslation(let source, let target, _):
            currentCommandTranscript = trimmed
            if source == .auto, let detected = LanguageDetector.detectLanguage(in: trimmed) {
                specialMode = .liveTranslation(source: source, target: target, detected: detected)
                if detected == .french || detected == .english {
                    detectedSpokenLanguage = detected
                }
            }
            if isFinal {
                commitLiveTranslationChunk(source: source, target: target, generation: generation)
            } else {
                silenceTimerTask?.cancel()
                let delayNanos = UInt64(effectiveEndOfUtteranceSilence * 1_000_000_000)
                silenceTimerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: delayNanos)
                    guard !Task.isCancelled, let self else { return }
                    guard self.activeListeningSessionID == sessionID,
                          self.conversationGeneration == generation else { return }
                    self.commitLiveTranslationChunk(source: source, target: target, generation: generation)
                }
            }

        case .none:
            break
        }
    }

    private func handleSpecialModeError(sessionID: UUID, generation: UUID) {
        guard activeListeningSessionID == sessionID,
              conversationGeneration == generation,
              specialMode.isActive else { return }

        switch specialMode {
        case .meetingRecording:
            if !meetingCurrentSegment.isEmpty {
                meetingTranscriptSegments.append(meetingCurrentSegment)
                meetingCurrentSegment = ""
            }
            // Seamlessly rollover to keep recording long meetings across Apple's ~60s task cap.
            beginSpecialModeListening(generation: generation)
        case .liveTranslation(let source, let target, _):
            if !currentCommandTranscript.isEmpty {
                commitLiveTranslationChunk(source: source, target: target, generation: generation)
            } else {
                beginSpecialModeListening(generation: generation)
            }
        case .none:
            break
        }
    }

    private func commitLiveTranslationChunk(
        source: SupportedSpokenLanguage,
        target: SupportedSpokenLanguage,
        generation: UUID
    ) {
        let textToTranslate = currentCommandTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        currentCommandTranscript = ""
        // Capture raw spoken PCM audio BEFORE stopping listening so Gemini hears the real English/foreign speech directly!
        let audioWAV = speechRecognition.snapshotRecentAudio()?.makeWAVData16kHz(maxSeconds: 10.0)
        cancelTimersAndStopListening()

        guard !textToTranslate.isEmpty || audioWAV != nil else {
            beginSpecialModeListening(generation: generation)
            return
        }

        let detected = LanguageDetector.detectLanguage(in: textToTranslate)
        let effectiveTarget: SupportedSpokenLanguage
        if source == .auto {
            effectiveTarget = LanguageDetector.resolveTranslationTarget(
                detectedSource: detected,
                configuredTarget: target
            )
        } else {
            effectiveTarget = target == .auto ? .french : target
        }

        activeFlowTask?.cancel()
        activeFlowTask = Task { @MainActor [weak self] in
            guard let self, self.conversationGeneration == generation else { return }
            self.phase = .thinking
            let apiKey = self.keychain.load(.vertexAPIKey) ?? ""
            let config = AIRequestConfig(
                model: self.settings.vertexModel,
                fallbackEnabled: self.settings.vertexFallbackEnabled,
                fallbackModel: self.settings.vertexFallbackModel,
                apiKey: apiKey,
                userFirstName: self.settings.userFirstName,
                webSearchEnabled: false,
                toolsEnabled: false,
                personalityMode: .fast
            )
            do {
                let translated = try await self.aiService.translateLiveSpeech(
                    text: textToTranslate,
                    audioWAVData: audioWAV,
                    sourceLanguage: source.rawValue,
                    targetLanguage: effectiveTarget.rawValue,
                    config: config
                )
                guard !Task.isCancelled, self.conversationGeneration == generation else { return }
                self.phase = .speaking
                self.liveTranscript = translated
                _ = await self.speakWithOptionalBargeIn(translated, generation: generation)
                guard !Task.isCancelled, self.conversationGeneration == generation else { return }
                self.beginSpecialModeListening(generation: generation)
            } catch {
                self.lastErrorMessage = error.localizedDescription
                self.beginSpecialModeListening(generation: generation)
            }
        }
    }

    // MARK: - Speech & Stop-Only Barge-In Helpers

    private func speakDirect(_ text: String) async {
        let elevenKey = keychain.load(.elevenLabsAPIKey)
        let kokoroKey = keychain.load(.kokoroAPIKey)
        await speechSynthesis.speak(text, settings: settings, elevenLabsAPIKey: elevenKey, kokoroAPIKey: kokoroKey)
    }

    private func handleStreamedSentence(_ sentence: String, generation: UUID) async {
        guard conversationGeneration == generation, !bargeInTriggered else { return }
        if !streamedAnySentenceThisTurn {
            soundCues.stopThinkingPulse()
            phase = .speaking
            remoteCommands.updateNowPlaying(statusSubtitle: "Maya parle…")
        }
        streamedAnySentenceThisTurn = true
        liveTranscript = sentence
        _ = await speakWithOptionalBargeIn(sentence, generation: generation)
    }

    private func startStopOnlyBargeInListener(generation: UUID) -> UUID? {
        let sessionID = try? speechRecognition.startListening(
            locale: Locale(identifier: "fr-FR"),
            contextualStrings: ["stop", "Stop"],
            onTranscript: { [weak self] sid, partial, _ in
                guard let self, self.activeListeningSessionID == sid, self.phase == .speaking else { return }
                if IntentClassifier.isStopBargeInPhrase(partial) {
                    self.bargeInTriggered = true
                    self.speechSynthesis.stop()
                }
            },
            onError: { [weak self] sid, _ in
                guard let self,
                      self.activeListeningSessionID == sid,
                      self.phase == .speaking,
                      self.conversationGeneration == generation,
                      !self.bargeInTriggered else { return }
                // Automatically re-arm stop-only listening if ASR times out during a long reply.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard let self,
                          self.phase == .speaking,
                          self.conversationGeneration == generation,
                          !self.bargeInTriggered else { return }
                    if let nextID = self.startStopOnlyBargeInListener(generation: generation) {
                        self.activeListeningSessionID = nextID
                    }
                }
            }
        )
        return sessionID
    }

    private func speakWithOptionalBargeIn(_ text: String, generation: UUID) async -> Bool {
        bargeInTriggered = false
        // Enabled across ALL audio routes (iPhone speaker via AEC .voiceChat, AirPods, Ray-Ban Meta).
        // ONLY the word "stop" interrupts playback (not "Maya").
        let enableBargeIn = settings.bargeInEnabled

        var startedBargeIn = false
        if enableBargeIn, let bargeSessionID = startStopOnlyBargeInListener(generation: generation) {
            activeListeningSessionID = bargeSessionID
            startedBargeIn = true
        }

        await speakDirect(text)

        if startedBargeIn {
            activeListeningSessionID = nil
            speechRecognition.stopListening()
        }

        return bargeInTriggered && conversationGeneration == generation
    }

    private func capturePhotoFromActiveSource() async throws -> Data {
        switch settings.photoSource {
        case .iphoneCamera:
            return try await cameraCapture.captureRearPhotoJPEG()
        case .metaGlasses:
            return try await metaGlasses.capturePhotoJPEG()
        }
    }

    static func shouldUseFastStreaming(for prompt: String) -> Bool {
        let norm = IntentClassifier.normalizeForMatching(prompt)
        let toolKeywords = [
            "meteo", "temps", "actualite", "news", "score", "match", "prix", "horaire", "ouvert",
            "ou suis je", "localisation", "adresse", "calendrier", "rdv", "rendez vous", "agenda",
            "rappel", "note", "retiens", "souviens", "oublie", "historique", "minuteur", "reveil",
            "alarme", "raccourci", "fitbit", "pas", "sommeil", "coeur", "cardiaque", "contact",
            "appelle", "sms", "message", "whatsapp", "mail", "email", "itineraire", "plans",
            "batterie", "musique", "chanson", "piste", "pause", "eau", "verre", "sport", "habitude",
            "repas", "calorie", "voiture", "parking", "maison", "travail", "briefing",
            // Real data deletion keywords MUST always go through full tool-calling agent!
            "supprim", "effac", "retir", "enlev", "vide", "oubli", "delet", "remov", "clear", "forget",
            "conversation", "memoire", "seance"
        ]
        return !toolKeywords.contains { norm.contains($0) }
    }

    private func executeToolOnMainActor(_ call: AIToolCall) async -> String {
        await toolsExecutor.execute(call)
    }

    private func speakErrorAndContinue(_ message: String, generation: UUID, silentReply: Bool = false) async {
        liveTranscript = message
        if !silentReply {
            phase = .speaking
            await speakDirect(message)
        }
        guard !Task.isCancelled, conversationGeneration == generation else { return }
        endConversationSilently()
    }

    private func endConversationSilently() {
        conversationGeneration = UUID()
        cancelAllTasksAndStopListening()
        soundCues.stopThinkingPulse()
        speechSynthesis.stop()
        activeConversation = nil
        specialMode = .none
        isOfflineFallbackActive = false
        activeToolLabel = nil
        pendingWakeMatch = nil
        currentCommandTranscript = ""
        liveTranscript = ""

        if isStandbyEnabled {
            enterStandbyListening()
        } else {
            phase = .idle
            remoteCommands.deactivate()
        }
    }

    /// Cleanly tears down audio, mic, and standby, persists data, and exits the sideloaded app.
    /// Keeps `standbyManuallyDisabled = false` so auto-standby resumes the next time the user opens Maya.
    private func shutdownApplicationCleanly() {
        conversationGeneration = UUID()
        isStandbyEnabled = false
        cancelAllTasksAndStopListening()
        soundCues.stopThinkingPulse()
        speechSynthesis.stop()
        remoteCommands.deactivate()
        audioSession.deactivate()
        activeConversation = nil
        recognizedSpeaker = nil
        specialMode = .none
        isOfflineFallbackActive = false
        activeToolLabel = nil
        pendingWakeMatch = nil
        currentCommandTranscript = ""
        liveTranscript = ""
        phase = .idle
        try? modelContext?.save()
        terminateApp()
    }

    // MARK: - On-Device Speaker Identification

    private func identifyCurrentSpeakerFromRecentAudio(resetIfUnmatched: Bool) {
        guard let audio = speechRecognition.snapshotRecentAudio(),
              let context = modelContext else {
            if resetIfUnmatched { recognizedSpeaker = nil }
            return
        }

        let profiles = (try? context.fetch(FetchDescriptor<VoiceProfile>())) ?? []
        guard !profiles.isEmpty else {
            recognizedSpeaker = nil
            return
        }

        let snapshots = profiles.map(\.snapshot)
        if let match = speakerRecognition.identifySpeaker(from: audio, profiles: snapshots) {
            recognizedSpeaker = match
        } else if resetIfUnmatched {
            recognizedSpeaker = nil
        }
    }

    private func restartCurrentListeningAfterRouteChange() {
        if phase == .standby && isStandbyEnabled {
            enterStandbyListening()
        } else if phase == .listeningCommand {
            let gen = conversationGeneration
            beginCommandListening(generation: gen)
        }
    }

    // MARK: - Persistence Helpers

    private func ensureActiveConversation(initialPrompt: String) -> Conversation {
        if let existing = activeConversation {
            return existing
        }
        let conversation = Conversation(
            title: TextProcessing.makeConversationTitle(from: initialPrompt)
        )
        modelContext?.insert(conversation)
        try? modelContext?.save()
        activeConversation = conversation
        return conversation
    }

    private func appendMessage(
        role: MessageRole,
        content: String,
        imageData: Data?,
        to conversation: Conversation
    ) {
        let message = Message(
            role: role,
            content: content,
            createdAt: Date(),
            imageData: imageData,
            conversation: conversation
        )
        modelContext?.insert(message)
        if !conversation.messages.contains(where: { $0.id == message.id }) {
            conversation.messages.append(message)
        }
        conversation.updatedAt = Date()
        try? modelContext?.save()
    }

    // MARK: - Cleanup Helpers

    private func cancelTimersAndStopListening() {
        silenceTimerTask?.cancel()
        silenceTimerTask = nil
        inactivityTimerTask?.cancel()
        inactivityTimerTask = nil
        standbyRolloverTask?.cancel()
        standbyRolloverTask = nil
        activeListeningSessionID = nil
        speechRecognition.stopListening()
    }

    private func cancelAllTasksAndStopListening() {
        activeFlowTask?.cancel()
        activeFlowTask = nil
        cancelTimersAndStopListening()
    }
}
