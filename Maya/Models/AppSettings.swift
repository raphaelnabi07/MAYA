import Foundation
import Combine

enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case gemini
    case vertexAI
    case claude

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gemini: return "Gemini (Google AI Studio)"
        case .vertexAI: return "Gemini (Vertex AI — Google Cloud)"
        case .claude: return "Claude (Anthropic)"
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

struct GeminiModelPreset: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let note: String

    static let presets: [GeminiModelPreset] = [
        GeminiModelPreset(
            id: "gemini-flash-latest",
            label: "gemini-flash-latest (défaut)",
            note: "Alias officiel toujours à jour, rapide et multimodal"
        ),
        GeminiModelPreset(
            id: "gemini-2.5-flash-lite",
            label: "gemini-2.5-flash-lite",
            note: "Ultra léger, coût minimal, idéal pour maximiser les requêtes/jour"
        ),
        GeminiModelPreset(
            id: "gemini-2.5-flash",
            label: "gemini-2.5-flash",
            note: "Excellent équilibre vitesse, qualité vocale et vision"
        ),
        GeminiModelPreset(
            id: "gemini-2.0-flash",
            label: "gemini-2.0-flash",
            note: "Rapide et fiable pour texte et analyse photo"
        )
    ]
}

struct VertexModelPreset: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let note: String

    static let presets: [VertexModelPreset] = [
        VertexModelPreset(
            id: "gemini-2.5-flash-lite",
            label: "gemini-2.5-flash-lite (défaut)",
            note: "Ultra économique (~65 000 requêtes / 10 $), rapide et multimodal"
        ),
        VertexModelPreset(
            id: "gemini-2.5-flash",
            label: "gemini-2.5-flash",
            note: "Très haute qualité vocale et analyse photo précise"
        ),
        VertexModelPreset(
            id: "gemini-2.0-flash",
            label: "gemini-2.0-flash",
            note: "Rapide et fiable sur Google Cloud Vertex AI"
        )
    ]
}

struct ClaudeModelPreset: Identifiable, Hashable, Sendable {
    let id: String
    let label: String

    static let presets: [ClaudeModelPreset] = [
        ClaudeModelPreset(id: "claude-sonnet-4-20250514", label: "Claude Sonnet 4"),
        ClaudeModelPreset(id: "claude-3-5-haiku-latest", label: "Claude 3.5 Haiku (rapide)"),
        ClaudeModelPreset(id: "claude-3-7-sonnet-latest", label: "Claude 3.7 Sonnet")
    ]
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let userFirstName = "maya.userFirstName"
        static let aiProvider = "maya.aiProvider"
        static let geminiModel = "maya.geminiModel"
        static let geminiFallbackEnabled = "maya.geminiFallbackEnabled"
        static let geminiFallbackModel = "maya.geminiFallbackModel"
        static let vertexModel = "maya.vertexModel"
        static let vertexFallbackEnabled = "maya.vertexFallbackEnabled"
        static let vertexFallbackModel = "maya.vertexFallbackModel"
        static let claudeModel = "maya.claudeModel"
        static let photoSource = "maya.photoSource"
        static let ttsEngine = "maya.ttsEngine"
        static let appleVoiceIdentifier = "maya.appleVoiceIdentifier"
        static let elevenLabsVoiceID = "maya.elevenLabsVoiceID"
        static let elevenLabsVoiceName = "maya.elevenLabsVoiceName"
        static let speechRate = "maya.speechRate"
    }

    private let defaults: UserDefaults

    @Published var userFirstName: String {
        didSet { defaults.set(userFirstName, forKey: Keys.userFirstName) }
    }

    @Published var aiProvider: AIProvider {
        didSet { defaults.set(aiProvider.rawValue, forKey: Keys.aiProvider) }
    }

    @Published var geminiModel: String {
        didSet { defaults.set(geminiModel, forKey: Keys.geminiModel) }
    }

    @Published var geminiFallbackEnabled: Bool {
        didSet { defaults.set(geminiFallbackEnabled, forKey: Keys.geminiFallbackEnabled) }
    }

    @Published var geminiFallbackModel: String {
        didSet { defaults.set(geminiFallbackModel, forKey: Keys.geminiFallbackModel) }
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

    @Published var claudeModel: String {
        didSet { defaults.set(claudeModel, forKey: Keys.claudeModel) }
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.userFirstName = defaults.string(forKey: Keys.userFirstName) ?? ""
        self.aiProvider = AIProvider(rawValue: defaults.string(forKey: Keys.aiProvider) ?? "") ?? .gemini
        self.geminiModel = defaults.string(forKey: Keys.geminiModel) ?? "gemini-flash-latest"
        if defaults.object(forKey: Keys.geminiFallbackEnabled) == nil {
            self.geminiFallbackEnabled = true
        } else {
            self.geminiFallbackEnabled = defaults.bool(forKey: Keys.geminiFallbackEnabled)
        }
        self.geminiFallbackModel = defaults.string(forKey: Keys.geminiFallbackModel) ?? "gemini-2.5-flash-lite"
        self.vertexModel = defaults.string(forKey: Keys.vertexModel) ?? "gemini-2.5-flash-lite"
        if defaults.object(forKey: Keys.vertexFallbackEnabled) == nil {
            self.vertexFallbackEnabled = true
        } else {
            self.vertexFallbackEnabled = defaults.bool(forKey: Keys.vertexFallbackEnabled)
        }
        self.vertexFallbackModel = defaults.string(forKey: Keys.vertexFallbackModel) ?? "gemini-2.5-flash"
        self.claudeModel = defaults.string(forKey: Keys.claudeModel) ?? "claude-sonnet-4-20250514"
        self.photoSource = PhotoSource(rawValue: defaults.string(forKey: Keys.photoSource) ?? "") ?? .iphoneCamera
        self.ttsEngine = TTSEngine(rawValue: defaults.string(forKey: Keys.ttsEngine) ?? "") ?? .apple
        self.appleVoiceIdentifier = defaults.string(forKey: Keys.appleVoiceIdentifier) ?? ""
        self.elevenLabsVoiceID = defaults.string(forKey: Keys.elevenLabsVoiceID) ?? ""
        self.elevenLabsVoiceName = defaults.string(forKey: Keys.elevenLabsVoiceName) ?? ""
        let storedRate = defaults.float(forKey: Keys.speechRate)
        self.speechRate = storedRate > 0 ? storedRate : 0.52
    }

    var greetingPrompt: String {
        let trimmed = userFirstName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "Je t'écoute ?"
        }
        return "Je t'écoute \(trimmed) ?"
    }
}
