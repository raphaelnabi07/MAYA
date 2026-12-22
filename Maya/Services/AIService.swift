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
    let webSearchEnabled: Bool
    let toolsEnabled: Bool
    let memoryContext: String

    init(
        model: String = "gemini-3.5-flash-lite",
        fallbackEnabled: Bool = true,
        fallbackModel: String = "gemini-3.5-flash",
        apiKey: String,
        userFirstName: String = "",
        webSearchEnabled: Bool = true,
        toolsEnabled: Bool = true,
        memoryContext: String = ""
    ) {
        self.model = model
        self.fallbackEnabled = fallbackEnabled
        self.fallbackModel = fallbackModel
        self.apiKey = apiKey
        self.userFirstName = userFirstName
        self.webSearchEnabled = webSearchEnabled
        self.toolsEnabled = toolsEnabled
        self.memoryContext = memoryContext
    }
}

struct AIReplyResult: Sendable, Equatable {
    let text: String
    let usedModel: String
    let usedFallback: Bool
    let executedTools: [String]

    init(text: String, usedModel: String, usedFallback: Bool, executedTools: [String] = []) {
        self.text = text
        self.usedModel = usedModel
        self.usedFallback = usedFallback
        self.executedTools = executedTools
    }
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
            let cleanMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if statusCode == 401 || statusCode == 403 {
                return "Accès Vertex AI refusé (\(statusCode)) : \(cleanMsg.isEmpty ? "vérifie ta clé ou ton JSON de compte de service." : cleanMsg)"
            }
            if statusCode == 404 {
                return "Modèle Vertex AI introuvable (404) : \(cleanMsg)"
            }
            return "Erreur Vertex AI (\(statusCode)) : \(cleanMsg)"
        case .quotaExceeded(let model):
            return "Quota atteint sur \(model) (erreur 429). Réessaie plus tard ou vérifie le modèle de secours."
        case .emptyResponse:
            return "L'assistant n'a renvoyé aucune réponse."
        }
    }
}

protocol AIServiceProviding: Sendable {
    func generateReply(
        history: [AIChatTurn],
        config: AIRequestConfig,
        toolExecutor: (@Sendable (AIToolCall) async -> String)?,
        onToolActivity: (@Sendable (String) -> Void)?
    ) async throws -> AIReplyResult
}

extension AIServiceProviding {
    func generateReply(history: [AIChatTurn], config: AIRequestConfig) async throws -> AIReplyResult {
        try await generateReply(history: history, config: config, toolExecutor: nil, onToolActivity: nil)
    }
}

final class AIService: AIServiceProviding, @unchecked Sendable {
    private let session: URLSession
    private let serviceAccountAuth: GoogleServiceAccountAuth
    private let maxToolRounds = 5

    init(session: URLSession = .shared) {
        self.session = session
        self.serviceAccountAuth = GoogleServiceAccountAuth(session: session)
    }

    func generateReply(
        history: [AIChatTurn],
        config: AIRequestConfig,
        toolExecutor: (@Sendable (AIToolCall) async -> String)? = nil,
        onToolActivity: (@Sendable (String) -> Void)? = nil
    ) async throws -> AIReplyResult {
        let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AIServiceError.missingAPIKey
        }

        let systemPrompt = Self.buildSystemPrompt(
            userFirstName: config.userFirstName,
            memoryContext: config.memoryContext
        )
        let primary = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePrimary = primary.isEmpty ? "gemini-3.5-flash-lite" : primary

        do {
            return try await runAgentLoop(
                history: history,
                systemPrompt: systemPrompt,
                model: effectivePrimary,
                apiKey: trimmedKey,
                config: config,
                usedFallback: false,
                toolExecutor: toolExecutor,
                onToolActivity: onToolActivity
            )
        } catch let error as AIServiceError {
            let fallback = config.fallbackModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if case .quotaExceeded = error,
               config.fallbackEnabled,
               !fallback.isEmpty,
               fallback != effectivePrimary {
                return try await runAgentLoop(
                    history: history,
                    systemPrompt: systemPrompt,
                    model: fallback,
                    apiKey: trimmedKey,
                    config: config,
                    usedFallback: true,
                    toolExecutor: toolExecutor,
                    onToolActivity: onToolActivity
                )
            }
            throw error
        }
    }

    static func buildSystemPrompt(
        userFirstName: String,
        memoryContext: String = "",
        now: Date = Date()
    ) -> String {
        let trimmedName = userFirstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameContext = trimmedName.isEmpty
            ? ""
            : "L'utilisateur s'appelle \(trimmedName). "

        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.timeZone = TimeZone.current
        df.dateFormat = "EEEE d MMMM yyyy, HH:mm (zzz)"
        let dateContext = df.string(from: now)

        let trimmedMemory = memoryContext.trimmingCharacters(in: .whitespacesAndNewlines)
        let memoryBlock = trimmedMemory.isEmpty
            ? ""
            : "\n\nMÉMOIRE ET CONTEXTE DES SESSIONS PRÉCÉDENTES :\n\(trimmedMemory)"

        return """
        Tu es Maya (Meta Assistante Yeux & Audio), une assistante vocale personnelle en français sur iPhone, AirPods ou lunettes Ray-Ban Meta. \
        \(nameContext)\
        Date et heure actuelles : \(dateContext). \
        Outils natifs : recherche Google en temps réel (`web_search`), GPS (`get_current_location`), calendrier, rappels, notes, mémoire longue durée (`save_memory`, `recall_memories`, `forget_memory`), recherche dans tout l'historique (`search_conversation_history`), minuteurs/réveils, raccourcis iOS, Fitbit, contacts, appels/SMS/Plans, batterie. \
        MÉMOIRE ACTIVE : dès qu'on te demande de retenir quelque chose ou qu'une personne partage un fait personnel durable (préférence, habitude, projet, allergie, proche), appelle `save_memory` (en renseignant `speaker_name` si la voix est identifiée). Si on te demande d'oublier une info, appelle `forget_memory`. Si on fait référence à une discussion antérieure absente du résumé, appelle `search_conversation_history`. \
        RECONNAISSANCE VOCALE : si un interlocuteur vocal est identifié dans le contexte ci-dessous, tu sais qui te parle actuellement et tu peux t'adresser à cette personne par son prénom (ou répondre directement si elle demande qui parle). \
        Appelle `web_search` pour toute info récente, `get_current_location` avant une recherche locale, et `get_fitbit_health` pour la santé. \
        RÈGLE DE CONCISION STRICTE : réponds toujours de manière très courte, directe et orale — 1 à 2 phrases maximum (environ 25 à 40 mots), droit au but, sans formule de politesse d'introduction ni remplissage inutile. Ne développe plus longuement que si l'utilisateur demande explicitement des détails ou une explication complète. \
        Aucun Markdown, aucun astérisque, aucune liste à puces. \
        Si une image est fournie, va droit à l'essentiel pour répondre à la question.\(memoryBlock)
        """
    }

    // MARK: - Multi-Step Agent Tool Calling Loop

    private func runAgentLoop(
        history: [AIChatTurn],
        systemPrompt: String,
        model: String,
        apiKey: String,
        config: AIRequestConfig,
        usedFallback: Bool,
        toolExecutor: (@Sendable (AIToolCall) async -> String)?,
        onToolActivity: (@Sendable (String) -> Void)?
    ) async throws -> AIReplyResult {
        var workingContents = Self.buildInitialContents(from: history)
        var executedTools: [String] = []

        let shouldAttachTools = config.toolsEnabled && (toolExecutor != nil || config.webSearchEnabled)
        let toolPayload: [[String: Any]]? = shouldAttachTools
            ? [["functionDeclarations": MayaToolDefinitions.declarations(includeWebSearch: config.webSearchEnabled)]]
            : nil

        for round in 0..<maxToolRounds {
            let allowToolsThisRound = round < (maxToolRounds - 1)
            let rawResponse = try await sendVertexRequest(
                model: model,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                contents: workingContents,
                tools: allowToolsThisRound ? toolPayload : nil
            )

            let parsed = Self.parseCandidate(from: rawResponse)

            if !parsed.functionCalls.isEmpty, allowToolsThisRound {
                if let rawContent = parsed.rawContent {
                    workingContents.append(rawContent)
                }

                var responseParts: [[String: Any]] = []
                for call in parsed.functionCalls {
                    executedTools.append(call.name)
                    onToolActivity?(MayaToolDefinitions.userFacingActivityLabel(for: call.name))

                    let output: String
                    if call.name == "web_search" {
                        let query = call.stringArg("query")
                        output = await performGroundedWebSearch(
                            query: query,
                            model: model,
                            apiKey: apiKey
                        )
                    } else if let toolExecutor {
                        output = await toolExecutor(call)
                    } else {
                        output = "Outil \(call.name) indisponible."
                    }

                    responseParts.append([
                        "functionResponse": [
                            "name": call.name,
                            "response": ["result": output]
                        ]
                    ])
                }

                workingContents.append([
                    "role": "user",
                    "parts": responseParts
                ])
                continue
            }

            guard !parsed.text.isEmpty else {
                throw AIServiceError.emptyResponse
            }

            return AIReplyResult(
                text: parsed.text,
                usedModel: model,
                usedFallback: usedFallback,
                executedTools: executedTools
            )
        }

        throw AIServiceError.emptyResponse
    }

    // MARK: - Grounded Google Search Sub-Call (Vertex AI Native Google Search)

    private func performGroundedWebSearch(query: String, model: String, apiKey: String) async -> String {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanQuery.isEmpty else {
            return "Requête de recherche vide."
        }

        let searchContents: [[String: Any]] = [[
            "role": "user",
            "parts": [["text": cleanQuery]]
        ]]

        let searchSystem = "Recherche sur Google et renvoie une synthèse factuelle, précise et à jour en français (chiffres, dates, météo, résultats exacts)."

        do {
            let raw = try await sendVertexRequest(
                model: model,
                apiKey: apiKey,
                systemPrompt: searchSystem,
                contents: searchContents,
                tools: [["googleSearch": [:] as [String: Any]]]
            )
            let parsed = Self.parseCandidate(from: raw)
            return parsed.text.isEmpty ? "Aucun résultat trouvé sur Google pour « \(cleanQuery) »." : parsed.text
        } catch {
            return "Recherche Google temporairement indisponible : \(error.localizedDescription)"
        }
    }

    // MARK: - Low-Level Vertex AI HTTP Request

    private func sendVertexRequest(
        model: String,
        apiKey: String,
        systemPrompt: String,
        contents: [[String: Any]],
        tools: [[String: Any]]?
    ) async throws -> [String: Any] {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model

        let url: URL
        let authHeaderName: String
        let authHeaderValue: String

        if let serviceAccount = GoogleServiceAccountCredentials.parse(from: apiKey) {
            let encodedProject = serviceAccount.projectID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serviceAccount.projectID
            guard let saURL = URL(string: "https://aiplatform.googleapis.com/v1/projects/\(encodedProject)/locations/global/publishers/google/models/\(encodedModel):generateContent") else {
                throw AIServiceError.invalidURL
            }
            let bearerToken = try await serviceAccountAuth.accessToken(for: serviceAccount)
            url = saURL
            authHeaderName = "Authorization"
            authHeaderValue = "Bearer \(bearerToken)"
        } else {
            guard let keyURL = URL(string: "https://aiplatform.googleapis.com/v1/publishers/google/models/\(encodedModel):generateContent") else {
                throw AIServiceError.invalidURL
            }
            url = keyURL
            authHeaderName = "x-goog-api-key"
            authHeaderValue = apiKey
        }

        var payload: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": contents,
            "generationConfig": [
                "temperature": 0.55,
                "maxOutputTokens": 450
            ]
        ]

        if let tools, !tools.isEmpty {
            payload["tools"] = tools
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authHeaderValue, forHTTPHeaderField: authHeaderName)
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

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIServiceError.emptyResponse
        }
        return json
    }

    // MARK: - Payload & Response Parsing

    private static func buildInitialContents(from history: [AIChatTurn]) -> [[String: Any]] {
        history.map { turn in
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
    }

    private struct ParsedCandidate {
        let text: String
        let functionCalls: [AIToolCall]
        let rawContent: [String: Any]?
    }

    private static func parseCandidate(from json: [String: Any]) -> ParsedCandidate {
        guard let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return ParsedCandidate(text: "", functionCalls: [], rawContent: nil)
        }

        var textSegments: [String] = []
        var calls: [AIToolCall] = []

        for part in parts {
            if let text = part["text"] as? String {
                textSegments.append(text)
            }
            if let fnCall = part["functionCall"] as? [String: Any],
               let name = fnCall["name"] as? String {
                var stringArgs: [String: String] = [:]
                if let rawArgs = fnCall["args"] as? [String: Any] {
                    for (k, v) in rawArgs {
                        if let str = v as? String {
                            stringArgs[k] = str
                        } else if let num = v as? NSNumber {
                            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                                stringArgs[k] = num.boolValue ? "true" : "false"
                            } else {
                                stringArgs[k] = num.stringValue
                            }
                        }
                    }
                }
                calls.append(AIToolCall(name: name, arguments: stringArgs))
            }
        }

        let joinedText = textSegments
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ParsedCandidate(text: joinedText, functionCalls: calls, rawContent: content)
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
