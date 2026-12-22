import Combine
import Foundation
import SwiftData
import UIKit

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
    let toolsExecutor: MayaToolsExecuting
    let soundCues: SoundCuePlaying
    let speakerRecognition: SpeakerRecognitionProviding
    private let terminateApp: @MainActor () -> Void

    private var modelContext: ModelContext?

    // MARK: - Configurable Timings (tunable in unit tests)

    private let endOfUtteranceSilence: TimeInterval
    private let spokenPointConfirmDelay: TimeInterval
    private let inactivityTimeout: TimeInterval
    private let standbyRolloverInterval: TimeInterval

    // MARK: - Internal @MainActor Listening & Conversation State
    // All mutable state lives on @MainActor properties (never captured as local vars in @Sendable closures).

    private var activeListeningSessionID: UUID?
    private var conversationGeneration: UUID = UUID()
    private var pendingWakeMatch: WakeWordMatch?
    private var currentCommandTranscript: String = ""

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
        toolsExecutor: MayaToolsExecuting? = nil,
        soundCues: SoundCuePlaying? = nil,
        speakerRecognition: SpeakerRecognitionProviding = SpeakerRecognitionService(),
        terminateApp: (@MainActor () -> Void)? = nil,
        endOfUtteranceSilence: TimeInterval = 1.8,
        spokenPointConfirmDelay: TimeInterval = 0.35,
        inactivityTimeout: TimeInterval = 10.0,
        standbyRolloverInterval: TimeInterval = 50.0
    ) {
        let resolvedSettings = settings ?? AppSettings()
        let resolvedAudio = audioSession ?? AudioSessionManager()
        let resolvedFitbit = fitbitService ?? FitbitService(keychain: keychain)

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
        self.toolsExecutor = toolsExecutor ?? MayaToolsExecutor(
            settings: resolvedSettings,
            locationService: LocationService(),
            calendarService: CalendarRemindersService(),
            alarmService: AlarmAndTimerService(),
            contactsService: ContactsAndActionsService(),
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
        self.endOfUtteranceSilence = endOfUtteranceSilence
        self.spokenPointConfirmDelay = spokenPointConfirmDelay
        self.inactivityTimeout = inactivityTimeout
        self.standbyRolloverInterval = standbyRolloverInterval

        self.audioRoute = self.audioSession.currentRoute
        self.glassesState = self.metaGlasses.connectionState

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

    /// Tests the currently configured voice from Settings.
    func testCurrentVoice() {
        speechSynthesis.resetElevenLabsQuotaCooldown()
        let wasStandby = isStandbyEnabled && phase == .standby
        if wasStandby {
            cancelAllTasksAndStopListening()
        }
        let sample = "Bonjour\(settings.userFirstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : " \(settings.userFirstName.trimmingCharacters(in: .whitespacesAndNewlines))"), je suis Maya, ton assistante vocale."
        let apiKey = keychain.load(.elevenLabsAPIKey)

        Task { @MainActor [weak self] in
            guard let self else { return }
            try? self.audioSession.configureAndActivate()
            await self.speechSynthesis.speak(sample, settings: self.settings, elevenLabsAPIKey: apiKey)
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
            scheduleStandbyWakeSilenceTimer(for: sessionID, delay: endOfUtteranceSilence)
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

        let elevenKey = keychain.load(.elevenLabsAPIKey)
        await speechSynthesis.speak(settings.greetingPrompt, settings: settings, elevenLabsAPIKey: elevenKey)

        guard !Task.isCancelled, conversationGeneration == generation else { return }
        beginCommandListening(generation: generation)
    }

    // MARK: - Active Command Listening (1.8s silence / 10s inactivity timeout)

    private func beginCommandListening(generation: UUID) {
        guard conversationGeneration == generation else { return }

        cancelTimersAndStopListening()
        currentCommandTranscript = ""
        liveTranscript = ""
        phase = .listeningCommand
        remoteCommands.updateNowPlaying(statusSubtitle: "À l'écoute…")

        do {
            let sessionID = try speechRecognition.startListening(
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

        if isFinal {
            commitCommandTranscript(generation: generation)
        } else {
            scheduleCommandSilenceTimer(
                for: sessionID,
                generation: generation,
                delay: endOfUtteranceSilence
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

    private func processUserUtterance(_ rawText: String, generation: UUID) async {
        guard !Task.isCancelled, conversationGeneration == generation else { return }

        let intent = IntentClassifier.classify(rawText)

        switch intent {
        case .shutdownApp:
            soundCues.stopThinkingPulse()
            phase = .speaking
            liveTranscript = "À bientôt."
            remoteCommands.updateNowPlaying(statusSubtitle: "Extinction de Maya…")
            let elevenKey = keychain.load(.elevenLabsAPIKey)
            await speechSynthesis.speak("À bientôt.", settings: settings, elevenLabsAPIKey: elevenKey)
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            shutdownApplicationCleanly()
            return

        case .closeConversation:
            if settings.soundCuesEnabled {
                soundCues.playPauseCue()
            }
            endConversationSilently()
            return

        case .takeAndSavePhoto(let prompt):
            if settings.soundCuesEnabled {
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

                phase = .speaking
                liveTranscript = confirmation
                remoteCommands.updateNowPlaying(statusSubtitle: "Maya parle…")

                let elevenKey = keychain.load(.elevenLabsAPIKey)
                await speechSynthesis.speak(confirmation, settings: settings, elevenLabsAPIKey: elevenKey)
                guard !Task.isCancelled, conversationGeneration == generation else { return }

                endConversationSilently()
            } catch {
                guard !Task.isCancelled, conversationGeneration == generation else { return }
                let message = error.localizedDescription
                lastErrorMessage = message
                await speakErrorAndContinue(message, generation: generation)
            }

        case .photoQuestion(let command, let prompt):
            if settings.soundCuesEnabled {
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
                await sendPromptToAI(prompt: prompt, imageJPEGData: jpegData, generation: generation)
            } catch {
                soundCues.stopThinkingPulse()
                guard !Task.isCancelled, conversationGeneration == generation else { return }
                let message = error.localizedDescription
                lastErrorMessage = message
                await speakErrorAndContinue(message, generation: generation)
            }

        case .textQuestion(let prompt):
            guard !prompt.isEmpty else {
                endConversationSilently()
                return
            }
            if settings.soundCuesEnabled {
                soundCues.playEndOfSpeechTum()
            }
            await sendPromptToAI(prompt: prompt, imageJPEGData: nil, generation: generation)
        }
    }

    private func sendPromptToAI(prompt: String, imageJPEGData: Data?, generation: UUID) async {
        guard !Task.isCancelled, conversationGeneration == generation else { return }

        phase = .thinking
        liveTranscript = prompt
        lastErrorMessage = nil
        remoteCommands.updateNowPlaying(statusSubtitle: "Maya réfléchit…")
        if settings.soundCuesEnabled {
            soundCues.startThinkingPulse()
        }

        let conversation = ensureActiveConversation(initialPrompt: prompt)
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
            memoryContext: memoryContext
        )

        do {
            activeToolLabel = nil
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

            appendMessage(role: .assistant, content: result.text, imageData: nil, to: conversation)

            phase = .speaking
            liveTranscript = result.text
            remoteCommands.updateNowPlaying(statusSubtitle: "Maya parle…")

            let elevenKey = keychain.load(.elevenLabsAPIKey)
            await speechSynthesis.speak(result.text, settings: settings, elevenLabsAPIKey: elevenKey)
            guard !Task.isCancelled, conversationGeneration == generation else { return }

            // If the AI did NOT end with a question, ask "Tu veux répondre ?" before listening.
            if !TextProcessing.endsWithQuestion(result.text) {
                await speechSynthesis.speak("Tu veux répondre ?", settings: settings, elevenLabsAPIKey: elevenKey)
                guard !Task.isCancelled, conversationGeneration == generation else { return }
            }

            beginCommandListening(generation: generation)
        } catch {
            soundCues.stopThinkingPulse()
            activeToolLabel = nil
            guard !Task.isCancelled, conversationGeneration == generation else { return }
            let message = error.localizedDescription
            lastErrorMessage = message
            await speakErrorAndContinue(message, generation: generation)
        }
    }

    private func executeToolOnMainActor(_ call: AIToolCall) async -> String {
        await toolsExecutor.execute(call)
    }

    private func speakErrorAndContinue(_ message: String, generation: UUID) async {
        phase = .speaking
        liveTranscript = message
        let elevenKey = keychain.load(.elevenLabsAPIKey)
        await speechSynthesis.speak(message, settings: settings, elevenLabsAPIKey: elevenKey)
        guard !Task.isCancelled, conversationGeneration == generation else { return }
        endConversationSilently()
    }

    private func endConversationSilently() {
        conversationGeneration = UUID()
        cancelAllTasksAndStopListening()
        soundCues.stopThinkingPulse()
        speechSynthesis.stop()
        activeConversation = nil
        recognizedSpeaker = nil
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
