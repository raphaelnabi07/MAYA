import Foundation
import Combine
import SwiftUI

enum AppThemeMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case dark
    case light
    case system

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dark: return "Sombre"
        case .light: return "Clair"
        case .system: return "Système"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum AssistantPersonalityMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case fast
    case coach
    case study
    case discreet

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fast: return "Rapide"
        case .coach: return "Coach"
        case .study: return "Étude"
        case .discreet: return "Discret"
        }
    }

    var shortDescription: String {
        switch self {
        case .fast: return "1 à 2 phrases directes et efficaces"
        case .coach: return "Énergique, orienté sport et objectifs"
        case .study: return "Pédagogue, explications claires étape par étape"
        case .discreet: return "Ultra-court et volume vocal adouci"
        }
    }
}

enum PhotoSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case iphoneCamera
    case metaGlasses

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .iphoneCamera: return "Caméra arrière iPhone"
        case .metaGlasses: return "Lunettes Ray-Ban Meta"
        }
    }
}

enum TTSEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case apple
    case elevenLabs

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .apple: return "Voix Apple (gratuit)"
        case .elevenLabs: return "ElevenLabs (repli auto Apple)"
        }
    }
}

struct VertexModelPreset: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let note: String

    static let presets: [VertexModelPreset] = [
        VertexModelPreset(
            id: "gemini-3.5-flash-lite",
            label: "gemini-3.5-flash-lite (défaut)",
            note: "Ultra rapide et ultra économique sur Google Cloud Vertex AI"
        ),
        VertexModelPreset(
            id: "gemini-3.5-flash",
            label: "gemini-3.5-flash",
            note: "Très haute qualité vocale, outils et analyse photo précise"
        ),
        VertexModelPreset(
            id: "gemini-3.8-flash",
            label: "gemini-3.8-flash",
            note: "Dernière génération Flash Vertex AI"
        ),
        VertexModelPreset(
            id: "gemini-2.5-flash",
            label: "gemini-2.5-flash",
            note: "Ancien modèle de compatibilité si activé sur le projet"
        )
    ]
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let userFirstName = "maya.userFirstName"
        static let vertexModel = "maya.vertexModel"
        static let vertexFallbackEnabled = "maya.vertexFallbackEnabled"
        static let vertexFallbackModel = "maya.vertexFallbackModel"
        static let photoSource = "maya.photoSource"
        static let ttsEngine = "maya.ttsEngine"
        static let appleVoiceIdentifier = "maya.appleVoiceIdentifier"
        static let elevenLabsVoiceID = "maya.elevenLabsVoiceID"
        static let elevenLabsVoiceName = "maya.elevenLabsVoiceName"
        static let speechRate = "maya.speechRate"
        static let webSearchEnabled = "maya.webSearchEnabled"
        static let alarmShortcutName = "maya.alarmShortcutName"
        static let fitbitClientID = "maya.fitbitClientID"
        static let soundCuesEnabled = "maya.soundCuesEnabled"
        static let standbyManuallyDisabled = "maya.standbyManuallyDisabled"
        static let themeMode = "maya.themeMode"
        static let personalityMode = "maya.personalityMode"
        static let endOfUtteranceSilence = "maya.endOfUtteranceSilence"
        static let bargeInEnabled = "maya.bargeInEnabled"
        static let streamingVoiceEnabled = "maya.streamingVoiceEnabled"
        static let translationTargetLanguage = "maya.translationTargetLanguage"
        static let dailyWaterGoal = "maya.dailyWaterGoal"
    }

    private let defaults: UserDefaults

    @Published var userFirstName: String {
        didSet { defaults.set(userFirstName, forKey: Keys.userFirstName) }
    }

    @Published var vertexModel: String {
        didSet { defaults.set(vertexModel, forKey: Keys.vertexModel) }
    }

    @Published var vertexFallbackEnabled: Bool {
        didSet { defaults.set(vertexFallbackEnabled, forKey: Keys.vertexFallbackEnabled) }
    }

    @Published var vertexFallbackModel: String {
        didSet { defaults.set(vertexFallbackModel, forKey: Keys.vertexFallbackModel) }
    }

    @Published var photoSource: PhotoSource {
        didSet { defaults.set(photoSource.rawValue, forKey: Keys.photoSource) }
    }

    @Published var ttsEngine: TTSEngine {
        didSet { defaults.set(ttsEngine.rawValue, forKey: Keys.ttsEngine) }
    }

    @Published var appleVoiceIdentifier: String {
        didSet { defaults.set(appleVoiceIdentifier, forKey: Keys.appleVoiceIdentifier) }
    }

    @Published var elevenLabsVoiceID: String {
        didSet { defaults.set(elevenLabsVoiceID, forKey: Keys.elevenLabsVoiceID) }
    }

    @Published var elevenLabsVoiceName: String {
        didSet { defaults.set(elevenLabsVoiceName, forKey: Keys.elevenLabsVoiceName) }
    }

    @Published var speechRate: Float {
        didSet { defaults.set(speechRate, forKey: Keys.speechRate) }
    }

    @Published var webSearchEnabled: Bool {
        didSet { defaults.set(webSearchEnabled, forKey: Keys.webSearchEnabled) }
    }

    @Published var alarmShortcutName: String {
        didSet { defaults.set(alarmShortcutName, forKey: Keys.alarmShortcutName) }
    }

    @Published var fitbitClientID: String {
        didSet { defaults.set(fitbitClientID, forKey: Keys.fitbitClientID) }
    }

    @Published var soundCuesEnabled: Bool {
        didSet { defaults.set(soundCuesEnabled, forKey: Keys.soundCuesEnabled) }
    }

    @Published var standbyManuallyDisabled: Bool {
        didSet { defaults.set(standbyManuallyDisabled, forKey: Keys.standbyManuallyDisabled) }
    }

    @Published var themeMode: AppThemeMode {
        didSet { defaults.set(themeMode.rawValue, forKey: Keys.themeMode) }
    }

    @Published var personalityMode: AssistantPersonalityMode {
        didSet { defaults.set(personalityMode.rawValue, forKey: Keys.personalityMode) }
    }

    @Published var endOfUtteranceSilence: Double {
        didSet { defaults.set(endOfUtteranceSilence, forKey: Keys.endOfUtteranceSilence) }
    }

    @Published var bargeInEnabled: Bool {
        didSet { defaults.set(bargeInEnabled, forKey: Keys.bargeInEnabled) }
    }

    @Published var streamingVoiceEnabled: Bool {
        didSet { defaults.set(streamingVoiceEnabled, forKey: Keys.streamingVoiceEnabled) }
    }

    @Published var translationTargetLanguage: String {
        didSet { defaults.set(translationTargetLanguage, forKey: Keys.translationTargetLanguage) }
    }

    @Published var dailyWaterGoal: Int {
        didSet { defaults.set(dailyWaterGoal, forKey: Keys.dailyWaterGoal) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.userFirstName = defaults.string(forKey: Keys.userFirstName) ?? ""
        self.vertexModel = defaults.string(forKey: Keys.vertexModel) ?? "gemini-3.5-flash-lite"
        if defaults.object(forKey: Keys.vertexFallbackEnabled) == nil {
            self.vertexFallbackEnabled = true
        } else {
            self.vertexFallbackEnabled = defaults.bool(forKey: Keys.vertexFallbackEnabled)
        }
        self.vertexFallbackModel = defaults.string(forKey: Keys.vertexFallbackModel) ?? "gemini-3.5-flash"
        self.photoSource = PhotoSource(rawValue: defaults.string(forKey: Keys.photoSource) ?? "") ?? .iphoneCamera
        self.ttsEngine = TTSEngine(rawValue: defaults.string(forKey: Keys.ttsEngine) ?? "") ?? .apple
        self.appleVoiceIdentifier = defaults.string(forKey: Keys.appleVoiceIdentifier) ?? ""
        self.elevenLabsVoiceID = defaults.string(forKey: Keys.elevenLabsVoiceID) ?? ""
        self.elevenLabsVoiceName = defaults.string(forKey: Keys.elevenLabsVoiceName) ?? ""
        let storedRate = defaults.float(forKey: Keys.speechRate)
        self.speechRate = storedRate > 0 ? storedRate : 0.52
        if defaults.object(forKey: Keys.webSearchEnabled) == nil {
            self.webSearchEnabled = true
        } else {
            self.webSearchEnabled = defaults.bool(forKey: Keys.webSearchEnabled)
        }
        self.alarmShortcutName = defaults.string(forKey: Keys.alarmShortcutName) ?? "Maya Réveil"
        self.fitbitClientID = defaults.string(forKey: Keys.fitbitClientID) ?? ""
        if defaults.object(forKey: Keys.soundCuesEnabled) == nil {
            self.soundCuesEnabled = true
        } else {
            self.soundCuesEnabled = defaults.bool(forKey: Keys.soundCuesEnabled)
        }
        self.standbyManuallyDisabled = defaults.bool(forKey: Keys.standbyManuallyDisabled)
        self.themeMode = AppThemeMode(rawValue: defaults.string(forKey: Keys.themeMode) ?? "") ?? .dark
        self.personalityMode = AssistantPersonalityMode(rawValue: defaults.string(forKey: Keys.personalityMode) ?? "") ?? .fast
        let storedSilence = defaults.double(forKey: Keys.endOfUtteranceSilence)
        self.endOfUtteranceSilence = storedSilence >= 0.7 ? min(2.5, storedSilence) : 1.15
        if defaults.object(forKey: Keys.bargeInEnabled) == nil {
            self.bargeInEnabled = true
        } else {
            self.bargeInEnabled = defaults.bool(forKey: Keys.bargeInEnabled)
        }
        if defaults.object(forKey: Keys.streamingVoiceEnabled) == nil {
            self.streamingVoiceEnabled = true
        } else {
            self.streamingVoiceEnabled = defaults.bool(forKey: Keys.streamingVoiceEnabled)
        }
        self.translationTargetLanguage = defaults.string(forKey: Keys.translationTargetLanguage) ?? "français"
        let storedWaterGoal = defaults.integer(forKey: Keys.dailyWaterGoal)
        self.dailyWaterGoal = storedWaterGoal > 0 ? storedWaterGoal : 8
    }

    var greetingPrompt: String {
        let trimmed = userFirstName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Je t'écoute ?"
        }
        return "Je t'écoute \(trimmed) ?"
    }
}
