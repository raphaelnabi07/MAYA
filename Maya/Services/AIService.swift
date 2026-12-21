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
    let provider: AIProvider
    let geminiModel: String
    let geminiFallbackEnabled: Bool
    let geminiFallbackModel: String
    let vertexModel: String
    let vertexFallbackEnabled: Bool
    let vertexFallbackModel: String
    let claudeModel: String
    let apiKey: String
    let userFirstName: String

    init(
        provider: AIProvider,
        geminiModel: String = "gemini-flash-latest",
        geminiFallbackEnabled: Bool = true,
        geminiFallbackModel: String = "gemini-2.5-flash-lite",
        vertexModel: String = "gemini-2.5-flash-lite",
        vertexFallbackEnabled: Bool = true,
        vertexFallbackModel: String = "gemini-2.5-flash",
        claudeModel: String = "claude-sonnet-4-20250514",
        apiKey: String,
        userFirstName: String = ""
    ) {
        self.provider = provider
        self.geminiModel = geminiModel
        self.geminiFallbackEnabled = geminiFallbackEnabled
        self.geminiFallbackModel = geminiFallbackModel
        self.vertexModel = vertexModel
        self.vertexFallbackEnabled = vertexFallbackEnabled
        self.vertexFallbackModel = vertexFallbackModel
        self.claudeModel = claudeModel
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
    case missingAPIKey(AIProvider)
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case quotaExceeded(model: String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "Clé API \(provider.displayName) manquante. Ajoute-la dans les Réglages."
        case .invalidURL:
            return "URL de l'API invalide."
        case .httpError(let statusCode, let message):
            if statusCode == 401 || statusCode == 403 {
                return "Clé API refusée (erreur \(statusCode)). Vérifie ta clé dans les Réglages."
            }
            if statusCode == 404 {
                return "Modèle introuvable (erreur 404). Vérifie le nom du modèle dans les Réglages."
            }
            return "Erreur API (\(statusCode)) : \(message)"
        case .quotaExceeded(let model):
            return "Quota atteint sur \(model) (erreur 429). Réessaie plus tard ou active un modèle de secours."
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
            throw AIServiceError.missingAPIKey(config.provider)
        }

        let systemPrompt = Self.buildSystemPrompt(userFirstName: config.userFirstName)

        switch config.provider {
        case .gemini:
            return try await callGeminiWithFallback(
                history: history,
                systemPrompt: systemPrompt,
                primaryModel: config.geminiModel,
                fallbackEnabled: config.geminiFallbackEnabled,
                fallbackModel: config.geminiFallbackModel,
                apiKey: trimmedKey,
                isVertexAI: false
            )
        case .vertexAI:
            return try await callGeminiWithFallback(
                history: history,
                systemPrompt: systemPrompt,
                primaryModel: config.vertexModel,
                fallbackEnabled: config.vertexFallbackEnabled,
                fallbackModel: config.vertexFallbackModel,
                apiKey: trimmedKey,
                isVertexAI: true
            )
        case .claude:
            let reply = try await callClaude(
                history: history,
                systemPrompt: systemPrompt,
                model: config.claudeModel,
                apiKey: trimmedKey
            )
            return AIReplyResult(text: reply, usedModel: config.claudeModel, usedFallback: false)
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

    // MARK: - Gemini (Google AI Studio & Vertex AI)

    private func callGeminiWithFallback(
        history: [AIChatTurn],
        systemPrompt: String,
        primaryModel: String,
        fallbackEnabled: Bool,
        fallbackModel: String,
        apiKey: String,
        isVertexAI: Bool
    ) async throws -> AIReplyResult {
        let primary = primaryModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultModel = isVertexAI ? "gemini-2.5-flash-lite" : "gemini-flash-latest"
        let effectivePrimary = primary.isEmpty ? defaultModel : primary

        do {
            let text = try await callGemini(
                history: history,
                systemPrompt: systemPrompt,
                model: effectivePrimary,
                apiKey: apiKey,
                isVertexAI: isVertexAI
            )
            return AIReplyResult(text: text, usedModel: effectivePrimary, usedFallback: false)
        } catch let error as AIServiceError {
            let fallback = fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if case .quotaExceeded = error,
               fallbackEnabled,
               !fallback.isEmpty,
               fallback != effectivePrimary {
                let text = try await callGemini(
                    history: history,
                    systemPrompt: systemPrompt,
                    model: fallback,
                    apiKey: apiKey,
                    isVertexAI: isVertexAI
                )
                return AIReplyResult(text: text, usedModel: fallback, usedFallback: true)
            }
            throw error
        }
    }

    private func callGemini(
        history: [AIChatTurn],
        systemPrompt: String,
        model: String,
        apiKey: String,
        isVertexAI: Bool
    ) async throws -> String {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let url: URL
        if isVertexAI {
            guard let vertexURL = URL(string: "https://aiplatform.googleapis.com/v1/publishers/google/models/\(encodedModel):generateContent") else {
                throw AIServiceError.invalidURL
            }
            url = vertexURL
        } else {
            var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent")
            components?.queryItems = [URLQueryItem(name: "key", value: apiKey)]
            guard let aiStudioURL = components?.url else {
                throw AIServiceError.invalidURL
            }
            url = aiStudioURL
        }

        let contents: [[String: Any]] = history.map { turn in
            var parts: [[String: Any]] = []
            if let imageData = turn.imageJPEGData {
                if isVertexAI {
                    parts.append([
                        "inlineData": [
                            "mimeType": "image/jpeg",
                            "data": imageData.base64EncodedString()
                        ]
                    ])
                } else {
                    parts.append([
                        "inline_data": [
                            "mime_type": "image/jpeg",
                            "data": imageData.base64EncodedString()
                        ]
                    ])
                }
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

        let systemKey = isVertexAI ? "systemInstruction" : "system_instruction"
        let payload: [String: Any] = [
            systemKey: [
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
        if isVertexAI {
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }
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

        let decoded = try JSONDecoder().decode(GeminiResponse.self, from: data)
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

    // MARK: - Claude (Anthropic)

    private func callClaude(
        history: [AIChatTurn],
        systemPrompt: String,
        model: String,
        apiKey: String
    ) async throws -> String {
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            throw AIServiceError.invalidURL
        }

        let effectiveModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "claude-sonnet-4-20250514"
            : model.trimmingCharacters(in: .whitespacesAndNewlines)

        let messages: [[String: Any]] = history.map { turn in
            var blocks: [[String: Any]] = []
            if let imageData = turn.imageJPEGData {
                blocks.append([
                    "type": "image",
                    "source": [
                        "type": "base64",
                        "media_type": "image/jpeg",
                        "data": imageData.base64EncodedString()
                    ]
                ])
            }
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            blocks.append([
                "type": "text",
                "text": text.isEmpty ? "Décris cette image." : text
            ])
            return [
                "role": turn.role == .user ? "user" : "assistant",
                "content": blocks
            ]
        }

        let payload: [String: Any] = [
            "model": effectiveModel,
            "max_tokens": 600,
            "system": systemPrompt,
            "messages": messages
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        if statusCode == 429 {
            throw AIServiceError.quotaExceeded(model: effectiveModel)
        }

        guard (200..<300).contains(statusCode) else {
            let serverMsg = Self.extractErrorMessage(from: data)
            throw AIServiceError.httpError(statusCode: statusCode, message: serverMsg)
        }

        let decoded = try JSONDecoder().decode(ClaudeResponse.self, from: data)
        let replyText = decoded.content
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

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

private struct GeminiResponse: Decodable {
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

private struct ClaudeResponse: Decodable {
    struct ContentBlock: Decodable {
        let type: String?
        let text: String?
    }
    let content: [ContentBlock]
}
