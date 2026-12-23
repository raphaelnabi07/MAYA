import Foundation

enum PhotoCommand: Equatable, Sendable {
    case lastGalleryPhoto
    case liveCamera
}

enum UserIntent: Equatable, Sendable {
    case shutdownApp
    case closeConversation
    case stopSpecialMode
    case startLiveTranslation(sourceLanguage: SupportedSpokenLanguage, targetLanguage: SupportedSpokenLanguage)
    case startMeetingRecording(title: String)
    case switchPersonalityMode(mode: AssistantPersonalityMode)
    case morningBriefing
    case saveCarSpot(prompt: String)
    case findCarSpot
    case mealPhotoCapture(prompt: String)
    case ocrPhotoRead(prompt: String)
    case takeAndSavePhoto(prompt: String)
    case photoQuestion(command: PhotoCommand, prompt: String)
    case textQuestion(prompt: String)
}

enum IntentClassifier {
    private static let exactShutdownPhrases: Set<String> = [
        "desactive toi",
        "desactives toi",
        "desactive maya",
        "desactives maya",
        "eteins toi",
        "eteint toi",
        "eteins maya",
        "eteint maya",
        "ferme toi",
        "fermes toi",
        "ferme l appli",
        "ferme l application",
        "ferme maya",
        "quitte l appli",
        "quitte l application",
        "quitte maya",
        "arrete toi completement"
    ]

    private static let shutdownLeadingFillers: [String] = [
        "maya ",
        "maia ",
        "ok ",
        "okay ",
        "bon ",
        "s il te plait ",
        "stp "
    ]

    private static let shutdownTrailingFillers: [String] = [
        " s il te plait",
        " s il vous plait",
        " stp",
        " maintenant",
        " completement",
        " maya",
        " maia"
    ]

    private static let exactStopPhrases: Set<String> = [
        "stop",
        "merci",
        "merci beaucoup",
        "merci bien",
        "c est gentil",
        "c est gentil merci",
        "merci c est gentil",
        "non merci",
        "c est tout",
        "cest tout",
        "non c est tout",
        "merci c est tout",
        "rien merci",
        "non rien",
        "arrete",
        "arretes",
        "au revoir",
        "merci maya",
        "merci maia",
        "merci beaucoup maya",
        "merci beaucoup maia",
        "maya merci",
        "maia merci",
        "stop maya",
        "non merci maya",
        "c est tout merci",
        "c est bon merci",
        "c est bon",
        "non c est bon",
        "pause",
        "en pause",
        "mets toi en pause",
        "mets toi en pause maya"
    ]

    private static let leadingStopFillers: [String] = [
        "maya ",
        "maia ",
        "ok ",
        "okay ",
        "bon ",
        "eh bien ",
        "ben ",
        "non ",
        "super ",
        "parfait ",
        "d accord ",
        "tres bien "
    ]

    private static let galleryTriggers: [String] = [
        "derniere photo",
        "photo de ma galerie",
        "photo dans ma galerie",
        "image de ma galerie",
        "derniere image de ma galerie",
        "derniere image"
    ]

    private static let pureTakePhotoPhrases: Set<String> = [
        "prends une photo",
        "prendre une photo",
        "prend une photo",
        "prends moi une photo",
        "prend moi une photo",
        "fais une photo",
        "faire une photo",
        "fait une photo",
        "fais moi une photo",
        "capture une photo",
        "capturer une photo",
        "prends photo",
        "fais photo",
        "une photo",
        "photo"
    ]

    private static let takePhotoLeadingFillers: [String] = [
        "maya ",
        "maia ",
        "ok ",
        "okay ",
        "allez ",
        "est ce que tu peux ",
        "peux tu ",
        "tu peux ",
        "s il te plait ",
        "s il vous plait ",
        "stp "
    ]

    private static let takePhotoTrailingFillers: [String] = [
        " s il te plait",
        " s il vous plait",
        " stp",
        " maintenant",
        " vite",
        " pour moi",
        " maya",
        " maia"
    ]

    private static let cameraTriggers: [String] = [
        "devant moi",
        "en face de moi",
        "ce que je vois",
        "ce que je regarde",
        "prends une photo",
        "prendre une photo",
        "prend une photo",
        "fais une photo",
        "faire une photo",
        "capture une photo",
        "regarde autour de moi"
    ]

    static func classify(_ transcript: String) -> UserIntent {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .textQuestion(prompt: "")
        }

        if isShutdownPhrase(trimmed) {
            return .shutdownApp
        }

        if isStopSpecialModePhrase(trimmed) {
            return .stopSpecialMode
        }

        if isStopPhrase(trimmed) {
            return .closeConversation
        }

        let normalized = normalizeForMatching(trimmed)

        if let mode = detectPersonalitySwitch(normalized) {
            return .switchPersonalityMode(mode: mode)
        }

        if let pair = detectLiveTranslationStart(normalized) {
            return .startLiveTranslation(sourceLanguage: pair.source, targetLanguage: pair.target)
        }

        if isMeetingRecordingStart(normalized) {
            return .startMeetingRecording(title: trimmed)
        }

        if isMorningBriefing(normalized) {
            return .morningBriefing
        }

        if isSaveCarSpot(normalized) {
            return .saveCarSpot(prompt: trimmed)
        }

        if isFindCarSpot(normalized) {
            return .findCarSpot
        }

        if isMealPhotoCommand(normalized) {
            return .mealPhotoCapture(prompt: trimmed)
        }

        if isOCRReadCommand(normalized) {
            return .ocrPhotoRead(prompt: trimmed)
        }

        if isPureTakePhotoPhrase(trimmed) {
            return .takeAndSavePhoto(prompt: trimmed)
        }

        for trigger in galleryTriggers {
            if normalized.contains(trigger) {
                return .photoQuestion(command: .lastGalleryPhoto, prompt: trimmed)
            }
        }

        for trigger in cameraTriggers {
            if normalized.contains(trigger) {
                return .photoQuestion(command: .liveCamera, prompt: trimmed)
            }
        }

        return .textQuestion(prompt: trimmed)
    }

    /// Strictly checks for the "stop" barge-in command while Maya is speaking.
    /// Deliberately excludes "Maya" and other filler words so ONLY "stop" interrupts playback.
    static func isStopBargeInPhrase(_ text: String) -> Bool {
        let normalized = normalizeForMatching(text)
        guard !normalized.isEmpty else { return false }
        let tokens = normalized.split(separator: " ").map(String.init)
        return tokens.contains("stop") || tokens.contains("stope") || tokens.contains("top") && normalized == "stop"
    }

    static func isStopPhrase(_ text: String) -> Bool {
        var normalized = normalizeForMatching(text)
        guard !normalized.isEmpty else { return false }

        if exactStopPhrases.contains(normalized) {
            return true
        }

        // Strip a single optional leading filler (e.g. "ok c'est tout", "maya stop")
        for filler in leadingStopFillers {
            if normalized.hasPrefix(filler) {
                let candidate = String(normalized.dropFirst(filler.count)).trimmingCharacters(in: .whitespaces)
                if exactStopPhrases.contains(candidate) {
                    return true
                }
            }
        }

        // Also handle trailing "maya" (e.g. "c'est tout maya")
        if normalized.hasSuffix(" maya") || normalized.hasSuffix(" maia") {
            let parts = normalized.split(separator: " ")
            normalized = parts.dropLast().joined(separator: " ")
            if exactStopPhrases.contains(normalized) {
                return true
            }
        }

        return false
    }

    static func isShutdownPhrase(_ text: String) -> Bool {
        var normalized = normalizeForMatching(text)
        guard !normalized.isEmpty else { return false }

        if exactShutdownPhrases.contains(normalized) {
            return true
        }

        var changed = true
        while changed {
            changed = false
            for filler in shutdownLeadingFillers where normalized.hasPrefix(filler) {
                normalized = String(normalized.dropFirst(filler.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
            for filler in shutdownTrailingFillers where normalized.hasSuffix(filler) {
                normalized = String(normalized.dropLast(filler.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }

        return exactShutdownPhrases.contains(normalized)
    }

    static func isPureTakePhotoPhrase(_ text: String) -> Bool {
        var normalized = normalizeForMatching(text)
        guard !normalized.isEmpty else { return false }

        if pureTakePhotoPhrases.contains(normalized) {
            return true
        }

        // Strip optional polite leading/trailing fillers (e.g. "tu peux prendre une photo s'il te plaît")
        var changed = true
        while changed {
            changed = false
            for filler in takePhotoLeadingFillers where normalized.hasPrefix(filler) {
                normalized = String(normalized.dropFirst(filler.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
            for filler in takePhotoTrailingFillers where normalized.hasSuffix(filler) {
                normalized = String(normalized.dropLast(filler.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }

        return pureTakePhotoPhrases.contains(normalized)
    }

    // MARK: - v4.0 Specialized Mode & Command Classifiers

    static func isStopSpecialModePhrase(_ text: String) -> Bool {
        let norm = normalizeForMatching(text)
        let triggers = [
            "quitte le mode traducteur",
            "arrete la traduction",
            "arrete le traducteur",
            "stop traduction",
            "termine la reunion",
            "arrete la reunion",
            "resume la reunion",
            "termine le cours",
            "resume le cours",
            "arrete l enregistrement",
            "termine l enregistrement"
        ]
        return triggers.contains { norm.contains($0) }
    }

    private static func detectPersonalitySwitch(_ normalized: String) -> AssistantPersonalityMode? {
        if normalized.contains("mode argumente") || normalized.contains("mode detaille") ||
           normalized.contains("reponses argumentees") || normalized.contains("reponses detaillees") ||
           normalized.contains("reponses longues") {
            return .detailed
        }
        if normalized.contains("mode tres court") || normalized.contains("reponses tres courtes") ||
           normalized.contains("reponses courtes") || normalized.contains("mode rapide") ||
           normalized.contains("mode normal") {
            return .fast
        }
        guard normalized.contains("mode") else { return nil }
        if normalized.contains("mode coach") { return .coach }
        if normalized.contains("mode etude") || normalized.contains("mode revision") { return .study }
        if normalized.contains("mode discret") || normalized.contains("mode chuchote") { return .discreet }
        return nil
    }

    private static func detectLiveTranslationStart(_ normalized: String) -> (source: SupportedSpokenLanguage, target: SupportedSpokenLanguage)? {
        let triggers = [
            "traduis ce que j entends",
            "traduire ce que j entends",
            "mode traducteur",
            "mode traduction",
            "traduction en direct",
            "traducteur en direct",
            "traduis de l ",
            "traduis du "
        ]
        guard triggers.contains(where: { normalized.contains($0) }) else { return nil }
        return LanguageDetector.parseLanguagePair(from: normalized)
    }

    private static func isMeetingRecordingStart(_ normalized: String) -> Bool {
        let triggers = [
            "enregistre cette reunion",
            "enregistre la reunion",
            "enregistre ce cours",
            "enregistre le cours",
            "mode reunion",
            "prends des notes de la reunion",
            "demarre l enregistrement"
        ]
        return triggers.contains { normalized.contains($0) }
    }

    private static func isMorningBriefing(_ normalized: String) -> Bool {
        let triggers = [
            "briefing du matin",
            "briefing matinal",
            "mon briefing",
            "resume de ma journee",
            "point du matin"
        ]
        return triggers.contains { normalized.contains($0) }
    }

    private static func isSaveCarSpot(_ normalized: String) -> Bool {
        let triggers = [
            "retiens ou j ai gare",
            "retiens ou je suis gare",
            "enregistre ma voiture",
            "enregistre ma place de parking",
            "sauvegarde ma place de parking",
            "note ou j ai gare",
            "je suis gare ici",
            "j ai gare ma voiture ici"
        ]
        return triggers.contains { normalized.contains($0) }
    }

    private static func isFindCarSpot(_ normalized: String) -> Bool {
        let triggers = [
            "ou est ma voiture",
            "ou j ai gare ma voiture",
            "ou ai je gare",
            "retrouve ma voiture",
            "ou est garee ma voiture",
            "ou est ma place de parking"
        ]
        return triggers.contains { normalized.contains($0) }
    }

    private static func isMealPhotoCommand(_ normalized: String) -> Bool {
        let triggers = [
            "analyse ce repas",
            "analyse mon repas",
            "note ce repas",
            "enregistre ce repas",
            "photographie ce repas",
            "photo de mon repas",
            "prends mon repas en photo",
            "calories dans ce plat",
            "calories de ce plat",
            "calories de ce repas",
            "analyse ce plat",
            "note ce plat",
            "enregistre ce plat"
        ]
        return triggers.contains { normalized.contains($0) }
    }

    private static func isOCRReadCommand(_ normalized: String) -> Bool {
        let triggers = [
            "lis ce menu",
            "lis moi ce menu",
            "lis cette notice",
            "lis moi cette notice",
            "lis ce panneau",
            "lis moi ce panneau",
            "lis ce texte",
            "lis moi ce texte",
            "lis cette etiquette",
            "lis cette affiche"
        ]
        return triggers.contains { normalized.contains($0) }
    }

    static func normalizeForMatching(_ text: String) -> String {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .replacingOccurrences(of: "’", with: " ")
            .replacingOccurrences(of: "'", with: " ")

        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        let scalars = folded.unicodeScalars.map { allowed.contains($0) ? Character($0) : Character(" ") }
        let collapsed = String(scalars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return collapsed
    }
}
