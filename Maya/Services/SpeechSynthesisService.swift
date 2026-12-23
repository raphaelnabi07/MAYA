import AVFoundation
import Foundation

struct AppleVoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String
    let qualityRank: Int // 3 = Premium, 2 = Améliorée, 1 = Standard

    var qualityLabel: String {
        switch qualityRank {
        case 3: return "Premium"
        case 2: return "Améliorée"
        default: return "Standard"
        }
    }

    var displayLabel: String {
        "\(name) (\(qualityLabel) · \(language))"
    }
}

struct ElevenLabsVoice: Identifiable, Hashable, Codable, Sendable {
    let voiceID: String
    let name: String
    let category: String?

    var id: String { voiceID }

    enum CodingKeys: String, CodingKey {
        case voiceID = "voice_id"
        case name
        case category
    }
}

@MainActor
protocol SpeechSynthesisProviding: AnyObject {
    var isUsingAppleFallbackForQuota: Bool { get }
    var lastFallbackNotice: String? { get }
    func speak(_ text: String, settings: AppSettings, elevenLabsAPIKey: String?, kokoroAPIKey: String?) async
    func stop()
    func fetchElevenLabsVoices(apiKey: String) async throws -> [ElevenLabsVoice]
    func fetchKokoroVoices(baseURL: String, apiKey: String?) async throws -> [String]
    func resetElevenLabsQuotaCooldown()
}

extension SpeechSynthesisProviding {
    var isUsingAppleFallbackForQuota: Bool { false }
    var lastFallbackNotice: String? { nil }
    func resetElevenLabsQuotaCooldown() {}
    func fetchKokoroVoices(baseURL: String, apiKey: String?) async throws -> [String] { [] }
    func speak(_ text: String, settings: AppSettings, elevenLabsAPIKey: String?) async {
        await speak(text, settings: settings, elevenLabsAPIKey: elevenLabsAPIKey, kokoroAPIKey: nil)
    }
}

@MainActor
final class SpeechSynthesisService: NSObject, SpeechSynthesisProviding {
    private let synthesizer = AVSpeechSynthesizer()
    private let urlSession: URLSession

    private var audioPlayer: AVAudioPlayer?
    private var appleContinuation: CheckedContinuation<Void, Never>?
    private var playerContinuation: CheckedContinuation<Void, Never>?

    private var elevenLabsQuotaExhaustedUntil: Date?
    private var lastElevenLabsKeyUsed: String?
    private(set) var lastFallbackNotice: String?

    var isUsingAppleFallbackForQuota: Bool {
        guard let until = elevenLabsQuotaExhaustedUntil else { return false }
        return Date() < until
    }

    func resetElevenLabsQuotaCooldown() {
        elevenLabsQuotaExhaustedUntil = nil
    }

    init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
        super.init()
        self.synthesizer.delegate = self
    }

    // MARK: - Voice Catalog

    static func availableFrenchAppleVoices() -> [AppleVoiceOption] {
        let voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("fr") }
            .map { voice in
                AppleVoiceOption(
                    id: voice.identifier,
                    name: voice.name,
                    language: voice.language,
                    qualityRank: qualityRank(for: voice.quality)
                )
            }
        return sortFrenchVoices(voices)
    }

    static func sortFrenchVoices(_ voices: [AppleVoiceOption]) -> [AppleVoiceOption] {
        voices.sorted { lhs, rhs in
            if lhs.qualityRank != rhs.qualityRank {
                return lhs.qualityRank > rhs.qualityRank
            }
            let lhsIsFrance = lhs.language.lowercased() == "fr-fr"
            let rhsIsFrance = rhs.language.lowercased() == "fr-fr"
            if lhsIsFrance != rhsIsFrance {
                return lhsIsFrance
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func qualityRank(for quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium:
            return 3
        case .enhanced:
            return 2
        default:
            return 1
        }
    }

    // MARK: - ElevenLabs API

    func fetchElevenLabsVoices(apiKey: String) async throws -> [ElevenLabsVoice] {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: "https://api.elevenlabs.io/v1/voices") else {
            return []
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue(trimmed, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await urlSession.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            throw NSError(
                domain: "ElevenLabs",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Impossible de charger les voix ElevenLabs (HTTP \(statusCode))."]
            )
        }

        struct VoicesEnvelope: Decodable {
            let voices: [ElevenLabsVoice]
        }

        let envelope = try JSONDecoder().decode(VoicesEnvelope.self, from: data)
        return envelope.voices.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - Kokoro Local TTS API (OpenAI-compatible /v1/audio/speech & /v1/audio/voices)

    nonisolated static func kokoroSpeechURL(from rawBaseURL: String) -> URL? {
        var trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.lowercased().hasSuffix("/v1/audio/speech") {
            return URL(string: trimmed)
        }
        if trimmed.lowercased().hasSuffix("/v1") {
            return URL(string: "\(trimmed)/audio/speech")
        }
        return URL(string: "\(trimmed)/v1/audio/speech")
    }

    nonisolated static func kokoroVoicesURL(from rawBaseURL: String) -> URL? {
        var trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "http://\(trimmed)"
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.lowercased().hasSuffix("/v1/audio/speech") {
            let base = String(trimmed.dropLast("/audio/speech".count))
            return URL(string: "\(base)/audio/voices")
        }
        if trimmed.lowercased().hasSuffix("/v1") {
            return URL(string: "\(trimmed)/audio/voices")
        }
        return URL(string: "\(trimmed)/v1/audio/voices")
    }

    func fetchKokoroVoices(baseURL: String, apiKey: String?) async throws -> [String] {
        guard let url = Self.kokoroVoicesURL(from: baseURL) else {
            throw NSError(
                domain: "Kokoro",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "URL Kokoro invalide (ex. http://100.xx.xx.xx:8880)."]
            )
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await urlSession.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            throw NSError(
                domain: "Kokoro",
                code: statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Serveur Kokoro inaccessible (HTTP \(statusCode)). Vérifie que ton PC est allumé."]
            )
        }

        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = dict["voices"] as? [String] {
            return list.sorted()
        }
        if let directList = try? JSONSerialization.jsonObject(with: data) as? [String] {
            return directList.sorted()
        }
        return ["ff_siwis"]
    }

    // MARK: - Speak & Stop

    func speak(
        _ text: String,
        settings: AppSettings,
        elevenLabsAPIKey: String?,
        kokoroAPIKey: String? = nil
    ) async {
        let cleaned = TextProcessing.cleanForSpeech(text)
        guard !cleaned.isEmpty else { return }

        stop()
        lastFallbackNotice = nil

        let targetVolume: Float = settings.personalityMode == .discreet ? 0.55 : 1.0

        if settings.ttsEngine == .kokoro {
            let voice = settings.kokoroVoiceID.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveVoice = voice.isEmpty ? "ff_siwis" : voice
            let played = await speakWithKokoro(
                text: cleaned,
                baseURL: settings.kokoroBaseURL,
                voiceID: effectiveVoice,
                speed: settings.kokoroSpeed,
                apiKey: kokoroAPIKey,
                volume: targetVolume
            )
            if played {
                return
            }
            lastFallbackNotice = "Serveur Kokoro injoignable : repli automatique sur la voix Apple."
        }

        if settings.ttsEngine == .elevenLabs,
           let apiKey = elevenLabsAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !apiKey.isEmpty,
           !settings.elevenLabsVoiceID.isEmpty {
            if lastElevenLabsKeyUsed != apiKey {
                lastElevenLabsKeyUsed = apiKey
                elevenLabsQuotaExhaustedUntil = nil
            }

            if !isUsingAppleFallbackForQuota {
                let outcome = await speakWithElevenLabs(
                    text: cleaned,
                    voiceID: settings.elevenLabsVoiceID,
                    apiKey: apiKey,
                    volume: targetVolume
                )
                switch outcome {
                case .played:
                    return
                case .quotaExhausted:
                    // Immediately switch to free Apple voice for subsequent turns with zero extra latency.
                    elevenLabsQuotaExhaustedUntil = Date().addingTimeInterval(3600)
                    lastFallbackNotice = "Crédits ElevenLabs épuisés : repli sur la voix Apple."
                case .failed:
                    break
                }
            }
        }

        await speakWithAppleVoice(
            text: cleaned,
            voiceIdentifier: settings.appleVoiceIdentifier,
            rate: settings.speechRate,
            volume: targetVolume
        )
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        resumeAppleContinuation()

        audioPlayer?.stop()
        audioPlayer = nil
        resumePlayerContinuation()
    }

    // MARK: - Private Synthesis Implementations

    private func speakWithAppleVoice(text: String, voiceIdentifier: String, rate: Float, volume: Float) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        utterance.pitchMultiplier = 1.0
        utterance.volume = volume

        if !voiceIdentifier.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: voiceIdentifier) {
            utterance.voice = chosen
        } else if let best = Self.availableFrenchAppleVoices().first,
                  let bestVoice = AVSpeechSynthesisVoice(identifier: best.id) {
            utterance.voice = bestVoice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.appleContinuation = continuation
            self.synthesizer.speak(utterance)
        }
    }

    private enum ElevenLabsOutcome {
        case played
        case quotaExhausted
        case failed
    }

    private func speakWithKokoro(
        text: String,
        baseURL: String,
        voiceID: String,
        speed: Float,
        apiKey: String?,
        volume: Float
    ) async -> Bool {
        guard let url = Self.kokoroSpeechURL(from: baseURL) else { return false }

        let clampedSpeed = Double(min(max(speed, 0.5), 2.0))
        let payload: [String: Any] = [
            "model": "kokoro",
            "input": text,
            "voice": voiceID,
            "response_format": "mp3",
            "speed": clampedSpeed
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // Fast timeout (4.5s) so Maya smoothly falls back to Apple voice when the home PC is off.
        request.timeoutInterval = 4.5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        if let token = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (audioData, response) = try await urlSession.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(statusCode), !audioData.isEmpty else {
                return false
            }

            let player = try AVAudioPlayer(data: audioData)
            player.delegate = self
            player.volume = volume
            player.prepareToPlay()
            self.audioPlayer = player

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                self.playerContinuation = continuation
                if !player.play() {
                    self.resumePlayerContinuation()
                }
            }
            return true
        } catch {
            return false
        }
    }

    private func speakWithElevenLabs(text: String, voiceID: String, apiKey: String, volume: Float) async -> ElevenLabsOutcome {
        guard let encodedID = voiceID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(encodedID)") else {
            return .failed
        }

        let payload: [String: Any] = [
            "text": text,
            "model_id": "eleven_multilingual_v2",
            "voice_settings": [
                "stability": 0.45,
                "similarity_boost": 0.75
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (audioData, response) = try await urlSession.data(for: request)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(statusCode), !audioData.isEmpty else {
                if Self.isElevenLabsQuotaExhausted(statusCode: statusCode, responseData: audioData) {
                    return .quotaExhausted
                }
                return .failed
            }

            let player = try AVAudioPlayer(data: audioData)
            player.delegate = self
            player.volume = volume
            player.prepareToPlay()
            self.audioPlayer = player

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                self.playerContinuation = continuation
                if !player.play() {
                    self.resumePlayerContinuation()
                }
            }
            return .played
        } catch {
            return .failed
        }
    }

    nonisolated static func isElevenLabsQuotaExhausted(statusCode: Int, responseData: Data) -> Bool {
        if statusCode == 401 || statusCode == 402 || statusCode == 429 {
            return true
        }
        let bodyLower = String(data: responseData, encoding: .utf8)?.lowercased() ?? ""
        return bodyLower.contains("quota_exceeded")
            || bodyLower.contains("character_limit")
            || bodyLower.contains("insufficient")
    }

    private func resumeAppleContinuation() {
        let cont = appleContinuation
        appleContinuation = nil
        cont?.resume()
    }

    private func resumePlayerContinuation() {
        let cont = playerContinuation
        playerContinuation = nil
        cont?.resume()
    }
}

extension SpeechSynthesisService: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.resumeAppleContinuation()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.resumeAppleContinuation()
        }
    }
}

extension SpeechSynthesisService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.audioPlayer = nil
            self?.resumePlayerContinuation()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            self?.audioPlayer = nil
            self?.resumePlayerContinuation()
        }
    }
}
