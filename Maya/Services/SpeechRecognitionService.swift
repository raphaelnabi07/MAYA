import AVFoundation
import Foundation
import Speech

enum SpeechRecognitionError: LocalizedError {
    case permissionDenied
    case recognizerUnavailable
    case invalidAudioFormat

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Autorisation microphone ou reconnaissance vocale refusée."
        case .recognizerUnavailable:
            return "La reconnaissance vocale française (fr-FR) est indisponible."
        case .invalidAudioFormat:
            return "Format audio d'entrée invalide."
        }
    }
}

@MainActor
protocol SpeechRecognitionProviding: AnyObject {
    func requestPermissions() async -> Bool
    func startListening(
        locale: Locale,
        contextualStrings: [String]?,
        onTranscript: @escaping @MainActor (UUID, String, Bool) -> Void,
        onError: @escaping @MainActor (UUID, Error) -> Void
    ) throws -> UUID
    func stopListening()
    func snapshotRecentAudio() -> CapturedVoiceAudio?
}

extension SpeechRecognitionProviding {
    func startListening(
        locale: Locale,
        onTranscript: @escaping @MainActor (UUID, String, Bool) -> Void,
        onError: @escaping @MainActor (UUID, Error) -> Void
    ) throws -> UUID {
        try startListening(locale: locale, contextualStrings: nil, onTranscript: onTranscript, onError: onError)
    }

    func startListening(
        onTranscript: @escaping @MainActor (UUID, String, Bool) -> Void,
        onError: @escaping @MainActor (UUID, Error) -> Void
    ) throws -> UUID {
        try startListening(locale: Locale(identifier: "fr-FR"), contextualStrings: nil, onTranscript: onTranscript, onError: onError)
    }

    func snapshotRecentAudio() -> CapturedVoiceAudio? { nil }
}

@MainActor
final class SpeechRecognitionService: SpeechRecognitionProviding {
    private let audioEngine = AVAudioEngine()
    private let defaultLocale = Locale(identifier: "fr-FR")
    private let audioCollector = AudioSampleCollector(maxDurationSeconds: 10.0)

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private var activeSessionID: UUID?
    private var transcriptHandler: (@MainActor (UUID, String, Bool) -> Void)?
    private var errorHandler: (@MainActor (UUID, Error) -> Void)?

    func requestPermissions() async -> Bool {
        let micGranted = await requestMicrophonePermission()
        guard micGranted else { return false }
        let speechStatus = await requestSpeechAuthorization()
        return speechStatus == .authorized
    }

    func startListening(
        locale: Locale = Locale(identifier: "fr-FR"),
        contextualStrings: [String]? = nil,
        onTranscript: @escaping @MainActor (UUID, String, Bool) -> Void,
        onError: @escaping @MainActor (UUID, Error) -> Void
    ) throws -> UUID {
        stopListening()

        let effectiveRecognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: defaultLocale)
        guard let recognizer = effectiveRecognizer, recognizer.isAvailable else {
            throw SpeechRecognitionError.recognizerUnavailable
        }

        let sessionID = UUID()
        self.activeSessionID = sessionID
        self.speechRecognizer = recognizer
        self.transcriptHandler = onTranscript
        self.errorHandler = onError

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        if let contextualStrings {
            request.contextualStrings = contextualStrings
        } else if locale.identifier.lowercased().hasPrefix("fr") {
            request.contextualStrings = WakeWordDetector.contextualHints
        } else {
            request.contextualStrings = ["Maya", "stop", "quit translation", "end meeting"]
        }
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            stopListening()
            throw SpeechRecognitionError.invalidAudioFormat
        }

        audioCollector.reset()
        Self.installAudioTap(
            on: inputNode,
            format: format,
            request: request,
            collector: audioCollector
        )

        audioEngine.prepare()
        try audioEngine.start()

        self.recognitionTask = makeRecognitionTask(
            recognizer: recognizer,
            request: request,
            sessionID: sessionID
        )

        return sessionID
    }

    func stopListening() {
        activeSessionID = nil
        transcriptHandler = nil
        errorHandler = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        recognitionTask?.cancel()
        recognitionTask = nil
    }

    func snapshotRecentAudio() -> CapturedVoiceAudio? {
        audioCollector.snapshot()
    }

    // MARK: - Nonisolated Callback Builders (Swift Concurrency safe)

    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest,
        collector: AudioSampleCollector
    ) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            collector.append(pcmBuffer: buffer)
        }
    }

    private nonisolated func makeRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        sessionID: UUID
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            Task { @MainActor [weak self] in
                self?.handleRecognitionUpdate(
                    sessionID: sessionID,
                    transcript: text,
                    isFinal: isFinal,
                    error: error
                )
            }
        }
    }

    private func handleRecognitionUpdate(
        sessionID: UUID,
        transcript: String?,
        isFinal: Bool,
        error: Error?
    ) {
        // Strictly ignore any callback belonging to a previous listening session.
        guard activeSessionID == sessionID else { return }

        if let transcript {
            transcriptHandler?(sessionID, transcript, isFinal)
        }

        if let error {
            errorHandler?(sessionID, error)
        }
    }

    private nonisolated func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private nonisolated func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}
