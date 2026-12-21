import Foundation

struct AIChatTurn: Sendable, Equatable {
    let role: MessageRole
    let text: String
    let imageJPEGData: Data?

    init(role: MessageRole, text: String, imageJPEGData: Data? = nil) {
        self.role = role
        self.text = text
        self.imageJPEGData = imageJPEGData
    }
}

struct AIRequestConfig: Sendable {
    let model: String
    let fallbackEnabled: Bool
    let fallbackModel: String
    let apiKey: String
    let userFirstName: String

    init(
        model: String = "gemini-2.5-flash-lite",
        fallbackEnabled: Bool = true,
        fallbackModel: String = "gemini-2.5-flash",
        apiKey: String,
        userFirstName: String = ""
    ) {
        self.model = model
        self.fallbackEnabled = fallbackEnabled
        self.fallbackModel = fallbackModel
        self.apiKey = apiKey
        self.userFirstName = userFirstName
    }
}

struct AIReplyResult: Sendable, Equatable {
    let text: String
    let usedModel: String
    let usedFallback: Bool
}

enum AIServiceError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case quotaExceeded(model: String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Clé API Vertex AI (Google Cloud) manquante. Ajoute-la dans les Réglages."
        case .invalidURL:
            return "URL de l'API Vertex AI invalide."
        case .httpError(let statusCode, let message):
            if statusCode == 401 || statusCode == 403 {
                return "Clé API Vertex AI refusée (erreur \(statusCode)). Vérifie ta clé dans les Réglages."
            }
            if statusCode == 404 {
                return "Modèle Vertex AI introuvable (erreur 404). Vérifie le nom du modèle dans les Réglages."
            }
            return "Erreur Vertex AI (\(statusCode)) : \(message)"
        case .quotaExceeded(let model):
            return "Quota atteint sur \(model) (erreur 429). Réessaie plus tard ou vérifie le modèle de secours."
        case .emptyResponse:
            return "L'assistant n'a renvoyé aucune réponse."
        }
    }
}

protocol AIServiceProviding: Sendable {
    func generateReply(history: [AIChatTurn], config: AIRequestConfig) async throws -> AIReplyResult
}

final class AIService: AIServiceProviding, @unchecked Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func generateReply(history: [AIChatTurn], config: AIRequestConfig) async throws -> AIReplyResult {
        let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AIServiceError.missingAPIKey
        }

        let systemPrompt = Self.buildSystemPrompt(userFirstName: config.userFirstName)
        let primary = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePrimary = primary.isEmpty ? "gemini-2.5-flash-lite" : primary

        do {
            let text = try await callVertexAI(
                history: history,
                systemPrompt: systemPrompt,
                model: effectivePrimary,
                apiKey: trimmedKey
            )
            return AIReplyResult(text: text, usedModel: effectivePrimary, usedFallback: false)
        } catch let error as AIServiceError {
            let fallback = config.fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if case .quotaExceeded = error,
               config.fallbackEnabled,
               !fallback.isEmpty,
               fallback != effectivePrimary {
                let text = try await callVertexAI(
                    history: history,
                    systemPrompt: systemPrompt,
                    model: fallback,
                    apiKey: trimmedKey
                )
                return AIReplyResult(text: text, usedModel: fallback, usedFallback: true)
            }
            throw error
        }
    }

    static func buildSystemPrompt(userFirstName: String) -> String {
        let trimmedName = userFirstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameContext = trimmedName.isEmpty
            ? ""
            : "L'utilisateur s'appelle \(trimmedName). "
        return """
        Tu es Maya (Meta Assistante Yeux & Audio), une assistante vocale personnelle en français utilisée sur iPhone, AirPods ou lunettes Ray-Ban Meta. \
        \(nameContext)\
        Réponds de manière naturelle, claire et concise pour être lue à voix haute (2 à 4 phrases maximum sauf si on te demande un développement détaillé). \
        N'utilise ni Markdown, ni astérisques, ni listes à puces complexes. \
        Si une image est fournie, décris précisément ce qui répond à la question de l'utilisateur.
        """
    }

    // MARK: - Vertex AI (Google Cloud Gemini API)

    private func callVertexAI(
        history: [AIChatTurn],
        systemPrompt: String,
        model: String,
        apiKey: String
    ) async throws -> String {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "https://aiplatform.googleapis.com/v1/publishers/google/models/\(encodedModel):generateContent") else {
            throw AIServiceError.invalidURL
        }

        let contents: [[String: Any]] = history.map { turn in
            var parts: [[String: Any]] = []
            if let imageData = turn.imageJPEGData {
                parts.append([
                    "inlineData": [
                        "mimeType": "image/jpeg",
                        "data": imageData.base64EncodedString()
                    ]
                ])
            }
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || parts.isEmpty {
                parts.append(["text": text.isEmpty ? "Décris cette image." : text])
            }
            return [
                "role": turn.role == .user ? "user" : "model",
                "parts": parts
            ]
        }

        let payload: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": contents,
            "generationConfig": [
                "temperature": 0.7,
                "maxOutputTokens": 600
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        if statusCode == 429 {
            throw AIServiceError.quotaExceeded(model: model)
        }

        guard (200..<300).contains(statusCode) else {
            let serverMsg = Self.extractErrorMessage(from: data)
            throw AIServiceError.httpError(statusCode: statusCode, message: serverMsg)
        }

        let decoded = try JSONDecoder().decode(VertexGeminiResponse.self, from: data)
        let replyText = decoded.candidates?
            .first?
            .content?
            .parts?
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !replyText.isEmpty else {
            throw AIServiceError.emptyResponse
        }
        return replyText
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errorDict = json["error"] as? [String: Any],
           let message = errorDict["message"] as? String {
            return message
        }
        return String(data: data, encoding: .utf8)?.prefix(180).description ?? "Réponse invalide"
    }
}

private struct VertexGeminiResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                let text: String?
            }
            let parts: [Part]?
        }
        let content: Content?
    }
    let candidates: [Candidate]?
}
