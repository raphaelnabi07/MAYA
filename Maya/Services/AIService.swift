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
    let personalityMode: AssistantPersonalityMode

    init(
        model: String = "gemini-3.5-flash-lite",
        fallbackEnabled: Bool = true,
        fallbackModel: String = "gemini-3.5-flash",
        apiKey: String,
        userFirstName: String = "",
        webSearchEnabled: Bool = true,
        toolsEnabled: Bool = true,
        memoryContext: String = "",
        personalityMode: AssistantPersonalityMode = .fast
    ) {
        self.model = model
        self.fallbackEnabled = fallbackEnabled
        self.fallbackModel = fallbackModel
        self.apiKey = apiKey
        self.userFirstName = userFirstName
        self.webSearchEnabled = webSearchEnabled
        self.toolsEnabled = toolsEnabled
        self.memoryContext = memoryContext
        self.personalityMode = personalityMode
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

    func streamDirectReply(
        history: [AIChatTurn],
        config: AIRequestConfig,
        onSentence: @escaping @Sendable (String) async -> Void
    ) async throws -> AIReplyResult

    func analyzeMealPhoto(
        imageJPEGData: Data,
        prompt: String,
        config: AIRequestConfig
    ) async throws -> ParsedMealNutrition

    func translateLiveSpeech(
        text: String,
        audioWAVData: Data?,
        sourceLanguage: String,
        targetLanguage: String,
        config: AIRequestConfig
    ) async throws -> String

    func summarizeMeetingTranscript(
        transcript: String,
        config: AIRequestConfig
    ) async throws -> (title: String, fullNote: String, spokenBrief: String)
}

extension AIServiceProviding {
    func generateReply(history: [AIChatTurn], config: AIRequestConfig) async throws -> AIReplyResult {
        try await generateReply(history: history, config: config, toolExecutor: nil, onToolActivity: nil)
    }

    func streamDirectReply(
        history: [AIChatTurn],
        config: AIRequestConfig,
        onSentence: @escaping @Sendable (String) async -> Void
    ) async throws -> AIReplyResult {
        let reply = try await generateReply(history: history, config: config, toolExecutor: nil, onToolActivity: nil)
        await onSentence(reply.text)
        return reply
    }

    func analyzeMealPhoto(
        imageJPEGData: Data,
        prompt: String,
        config: AIRequestConfig
    ) async throws -> ParsedMealNutrition {
        let reply = try await generateReply(
            history: [AIChatTurn(role: .user, text: prompt, imageJPEGData: imageJPEGData)],
            config: config,
            toolExecutor: nil,
            onToolActivity: nil
        )
        return MealNutritionParser.parse(from: reply.text)
    }

    func translateLiveSpeech(
        text: String,
        targetLanguage: String,
        config: AIRequestConfig
    ) async throws -> String {
        try await translateLiveSpeech(
            text: text,
            audioWAVData: nil,
            sourceLanguage: "auto",
            targetLanguage: targetLanguage,
            config: config
        )
    }

    func translateLiveSpeech(
        text: String,
        audioWAVData: Data?,
        sourceLanguage: String,
        targetLanguage: String,
        config: AIRequestConfig
    ) async throws -> String {
        let reply = try await generateReply(
            history: [AIChatTurn(role: .user, text: "Traduis en \(targetLanguage) : \(text)")],
            config: config,
            toolExecutor: nil,
            onToolActivity: nil
        )
        return reply.text
    }

    func summarizeMeetingTranscript(
        transcript: String,
        config: AIRequestConfig
    ) async throws -> (title: String, fullNote: String, spokenBrief: String) {
        let reply = try await generateReply(
            history: [AIChatTurn(role: .user, text: transcript)],
            config: config,
            toolExecutor: nil,
            onToolActivity: nil
        )
        return AIService.parseMeetingSummary(from: reply.text)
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
            memoryContext: config.memoryContext,
            personalityMode: config.personalityMode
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
        personalityMode: AssistantPersonalityMode = .fast,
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

        let styleRule: String
        switch personalityMode {
        case .fast:
            styleRule = "MODE TRÈS COURT ACTIF : réponds toujours de manière très courte, directe et orale — 1 à 2 phrases maximum (environ 25 à 40 mots), droit au but, sans formule de politesse d'introduction ni remplissage inutile."
        case .detailed:
            styleRule = "MODE ARGUMENTÉ ACTIF : fournis une réponse construite, claire et argumentée (4 à 7 phrases bien articulées avec arguments, nuances et conclusion concrète), fluide à lire à voix haute."
        case .coach:
            styleRule = "MODE COACH ACTIF : adopte un ton dynamique, motivant et orienté action/objectifs (sport, discipline, nutrition, productivité) en restant concis à l'oral (2 à 3 phrases max)."
        case .study:
            styleRule = "MODE ÉTUDE ACTIF : sois pédagogue et structurée, explique clairement étape par étape avec un exemple concret, tout en restant fluide à l'oral (3 à 5 phrases max)."
        case .discreet:
            styleRule = "MODE DISCRET ACTIF : réponds en une seule phrase ultra courte (15 mots max), factuelle, posée et discrète."
        }

        return """
        Tu es Maya (Meta Assistante Yeux & Audio), une assistante vocale personnelle en français sur iPhone, AirPods ou lunettes Ray-Ban Meta. \
        \(nameContext)\
        Date et heure actuelles : \(dateContext). \
        Outils natifs : recherche Google en temps réel (`web_search`), GPS (`get_current_location`), calendrier, rappels, rappels géolocalisés (`create_location_reminder`), notes, mémoire longue durée (`save_memory`, `recall_memories`, `forget_memory`), historique (`search_conversation_history`, `delete_conversation`), repas & nutrition (`get_meals_summary`, `delete_meal`), habitudes & hydratation (`log_habit`, `get_habits_summary`, `delete_habit`), voiture garée (`find_saved_spot`), minuteurs/réveils, musique (`control_media`), raccourcis iOS, Fitbit, contacts, appels/SMS/WhatsApp/Mail/Plans (`trigger_phone_action`), batterie. \
        MÉMOIRE & SUPPRESSIONS RÉELLES : dès qu'on te demande de retenir quelque chose ou qu'une personne partage un fait personnel durable, appelle `save_memory` (avec `speaker_name` si la voix est identifiée). Dès qu'on te demande d'oublier ou supprimer un souvenir, une conversation/historique, un verre d'eau, une séance de sport ou un repas, tu DOIS OBLIGATOIREMENT appeler l'outil réel correspondant (`forget_memory`, `delete_conversation`, `delete_habit`, `delete_meal`) avant de confirmer — ne prétends JAMAIS avoir supprimé une donnée sans avoir exécuté l'outil ! Si on fait référence à une discussion passée, appelle `search_conversation_history`. \
        BILINGUE FR/EN : l'utilisateur peut te parler en français ou en anglais. Comprends les deux langues naturellement ; si la demande est posée en anglais (hors demande de traduction), tu peux répondre en anglais ou en français selon le contexte. \
        RECONNAISSANCE VOCALE : si un interlocuteur vocal est identifié dans le contexte ci-dessous, tu sais qui te parle actuellement et tu peux l'appeler naturellement par son prénom. \
        Appelle `web_search` pour toute info récente, `get_current_location` avant une recherche locale, `get_fitbit_health` pour la santé, et `log_habit` quand l'utilisateur dit qu'il a bu de l'eau ou fait du sport. \
        \(styleRule) \
        Aucun Markdown, aucun astérisque, aucune liste à puces. \
        Si une image est fournie, va droit à l'essentiel pour répondre à la question.\(memoryBlock)
        """
    }

    // MARK: - Streaming Sentence-by-Sentence Reply (Low Latency)

    func streamDirectReply(
        history: [AIChatTurn],
        config: AIRequestConfig,
        onSentence: @escaping @Sendable (String) async -> Void
    ) async throws -> AIReplyResult {
        let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AIServiceError.missingAPIKey
        }

        let primary = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = primary.isEmpty ? "gemini-3.5-flash-lite" : primary
        let systemPrompt = Self.buildSystemPrompt(
            userFirstName: config.userFirstName,
            memoryContext: config.memoryContext,
            personalityMode: config.personalityMode
        )

        let maxTokens: Int
        switch config.personalityMode {
        case .detailed: maxTokens = 900
        case .study: maxTokens = 700
        case .discreet: maxTokens = 220
        case .fast, .coach: maxTokens = 450
        }

        let urlRequest = try await makeVertexURLRequest(
            model: effectiveModel,
            apiKey: trimmedKey,
            systemPrompt: systemPrompt,
            contents: Self.buildInitialContents(from: history),
            tools: nil,
            streaming: true,
            maxOutputTokens: maxTokens
        )

        let (bytes, response) = try await session.bytes(for: urlRequest)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        if statusCode == 429 {
            throw AIServiceError.quotaExceeded(model: effectiveModel)
        }
        guard (200..<300).contains(statusCode) else {
            throw AIServiceError.httpError(statusCode: statusCode, message: "Erreur streaming HTTP \(statusCode)")
        }

        var splitter = StreamSentenceSplitter()
        var fullText = ""

        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let jsonPayload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !jsonPayload.isEmpty, jsonPayload != "[DONE]",
                  let data = jsonPayload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let parsed = Self.parseCandidate(from: obj)
            if !parsed.text.isEmpty {
                fullText.append(parsed.text)
                let readySentences = splitter.append(parsed.text)
                for sentence in readySentences {
                    await onSentence(sentence)
                }
            }
        }

        if let tail = splitter.finish() {
            await onSentence(tail)
        }

        let cleanFull = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanFull.isEmpty else {
            throw AIServiceError.emptyResponse
        }

        let inChars = history.reduce(0) { $0 + $1.text.count }
        UsageTracker.shared.recordRequest(
            model: effectiveModel,
            inputChars: inChars + systemPrompt.count,
            outputChars: cleanFull.count,
            hadImage: history.contains { $0.imageJPEGData != nil }
        )

        return AIReplyResult(text: cleanFull, usedModel: effectiveModel, usedFallback: false, executedTools: [])
    }

    // MARK: - Specialized v4.0 Workflows (Meal Nutrition, Live Translation, Meeting Summary)

    func analyzeMealPhoto(
        imageJPEGData: Data,
        prompt: String,
        config: AIRequestConfig
    ) async throws -> ParsedMealNutrition {
        let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw AIServiceError.missingAPIKey }

        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-3.5-flash-lite"
            : config.model
        let mealSystem = """
        Tu es un expert nutritionniste. Analyse la photo de ce repas et réponds UNIQUEMENT avec un objet JSON valide (sans markdown) contenant exactement ces clés :
        {"name":"Nom court du plat en français","meal_type":"Petit-déjeuner|Déjeuner|Dîner|Collation","calories":500,"protein_g":35,"carbs_g":50,"fat_g":15,"ingredients":"Ingrédients principaux séparés par des virgules","spoken_summary":"Une phrase orale courte en français annonçant le plat, les calories et les protéines, et confirmant qu'il est enregistré dans la catégorie Repas."}
        """
        let contents = Self.buildInitialContents(from: [
            AIChatTurn(role: .user, text: prompt.isEmpty ? "Analyse ce repas et estime ses calories et macros." : prompt, imageJPEGData: imageJPEGData)
        ])
        let raw = try await sendVertexRequest(
            model: model,
            apiKey: trimmedKey,
            systemPrompt: mealSystem,
            contents: contents,
            tools: nil,
            maxOutputTokens: 500
        )
        let parsed = Self.parseCandidate(from: raw)
        return MealNutritionParser.parse(from: parsed.text)
    }

    func translateLiveSpeech(
        text: String,
        audioWAVData: Data? = nil,
        sourceLanguage: String = "auto",
        targetLanguage: String,
        config: AIRequestConfig
    ) async throws -> String {
        let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw AIServiceError.missingAPIKey }

        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-3.5-flash-lite"
            : config.model

        let directionRule: String
        if sourceLanguage.lowercased() == "auto" {
            directionRule = """
            Détecte automatiquement la langue parlée dans l'audio (ou le texte). \
            Si la personne parle dans une langue étrangère (notamment anglais, espagnol, allemand, italien, etc.), traduis fidèlement en \(targetLanguage). \
            Si la personne parle déjà en \(targetLanguage), traduis fidèlement en anglais (ou en français si la cible est l'anglais).
            """
        } else {
            directionRule = "Traduis fidèlement et naturellement depuis le \(sourceLanguage) vers le \(targetLanguage)."
        }

        let sys = """
        Tu es un interprète simultané professionnel de très haut niveau (français, anglais et langues internationales). \
        \(directionRule) \
        Si un extrait audio est joint, écoute PRIORITAIREMENT l'audio directement (la transcription locale peut contenir des erreurs phonétiques, notamment sur l'anglais). \
        Renvoie UNIQUEMENT la traduction orale naturelle, sans préfixe, sans explication, sans guillemets et sans Markdown.
        """

        var parts: [[String: Any]] = []
        if let wav = audioWAVData, !wav.isEmpty {
            parts.append([
                "inlineData": [
                    "mimeType": "audio/wav",
                    "data": wav.base64EncodedString()
                ]
            ])
        }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanText.isEmpty {
            let label = audioWAVData != nil
                ? "Écoute l'audio ci-dessus et traduis-le (indice de transcription approximative : « \(cleanText) »)."
                : cleanText
            parts.append(["text": label])
        } else if !parts.isEmpty {
            parts.append(["text": "Écoute l'audio ci-dessus et donne uniquement sa traduction orale."])
        }

        let contents: [[String: Any]] = [["role": "user", "parts": parts]]
        let raw = try await sendVertexRequest(
            model: model,
            apiKey: trimmedKey,
            systemPrompt: sys,
            contents: contents,
            tools: nil,
            maxOutputTokens: 320
        )
        let parsed = Self.parseCandidate(from: raw)
        guard !parsed.text.isEmpty else { throw AIServiceError.emptyResponse }
        return parsed.text
    }

    func summarizeMeetingTranscript(
        transcript: String,
        config: AIRequestConfig
    ) async throws -> (title: String, fullNote: String, spokenBrief: String) {
        let trimmedKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw AIServiceError.missingAPIKey }

        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-3.5-flash-lite"
            : config.model
        let sys = """
        Résume cette transcription de réunion ou de cours en français. Réponds UNIQUEMENT en JSON valide (sans markdown) :
        {"title":"Titre court (5 mots max)","full_note":"Résumé structuré clair avec points clés et actions à faire","spoken_summary":"Résumé oral très court en 2 phrases maximum confirmant que la note est enregistrée."}
        """
        let contents = Self.buildInitialContents(from: [AIChatTurn(role: .user, text: transcript)])
        let raw = try await sendVertexRequest(
            model: model,
            apiKey: trimmedKey,
            systemPrompt: sys,
            contents: contents,
            tools: nil,
            maxOutputTokens: 900
        )
        let parsed = Self.parseCandidate(from: raw)
        return Self.parseMeetingSummary(from: parsed.text)
    }

    static func parseMeetingSummary(from rawText: String) -> (title: String, fullNote: String, spokenBrief: String) {
        let clean = rawText
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let data = clean.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let title = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Résumé de réunion"
            let note = (dict["full_note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? clean
            let spoken = (dict["spoken_summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Résumé de la réunion enregistré dans tes notes."
            return (title.isEmpty ? "Résumé de réunion" : title, note, spoken)
        }
        return ("Résumé de réunion", clean, "Le résumé de la réunion a été enregistré dans tes notes.")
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

        let maxTokens: Int
        switch config.personalityMode {
        case .detailed: maxTokens = 900
        case .study: maxTokens = 700
        case .discreet: maxTokens = 240
        case .fast, .coach: maxTokens = 480
        }

        for round in 0..<maxToolRounds {
            let allowToolsThisRound = round < (maxToolRounds - 1)
            let rawResponse = try await sendVertexRequest(
                model: model,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                contents: workingContents,
                tools: allowToolsThisRound ? toolPayload : nil,
                maxOutputTokens: maxTokens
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
        tools: [[String: Any]]?,
        maxOutputTokens: Int = 450
    ) async throws -> [String: Any] {
        let request = try await makeVertexURLRequest(
            model: model,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            contents: contents,
            tools: tools,
            streaming: false,
            maxOutputTokens: maxOutputTokens
        )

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

        UsageTracker.shared.recordRequest(
            model: model,
            inputChars: request.httpBody?.count ?? 400,
            outputChars: data.count,
            hadImage: false
        )
        return json
    }

    private func makeVertexURLRequest(
        model: String,
        apiKey: String,
        systemPrompt: String,
        contents: [[String: Any]],
        tools: [[String: Any]]?,
        streaming: Bool,
        maxOutputTokens: Int
    ) async throws -> URLRequest {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let endpointAction = streaming ? ":streamGenerateContent?alt=sse" : ":generateContent"

        let url: URL
        let authHeaderName: String
        let authHeaderValue: String

        if let serviceAccount = GoogleServiceAccountCredentials.parse(from: apiKey) {
            let encodedProject = serviceAccount.projectID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? serviceAccount.projectID
            guard let saURL = URL(string: "https://aiplatform.googleapis.com/v1/projects/\(encodedProject)/locations/global/publishers/google/models/\(encodedModel)\(endpointAction)") else {
                throw AIServiceError.invalidURL
            }
            let bearerToken = try await serviceAccountAuth.accessToken(for: serviceAccount)
            url = saURL
            authHeaderName = "Authorization"
            authHeaderValue = "Bearer \(bearerToken)"
        } else {
            guard let keyURL = URL(string: "https://aiplatform.googleapis.com/v1/publishers/google/models/\(encodedModel)\(endpointAction)") else {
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
                "maxOutputTokens": maxOutputTokens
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
        return request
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
