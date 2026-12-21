import Foundation

enum PhotoCommand: Equatable, Sendable {
    case lastGalleryPhoto
    case liveCamera
}

enum UserIntent: Equatable, Sendable {
    case shutdownApp
    case closeConversation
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

        if isStopPhrase(trimmed) {
            return .closeConversation
        }

        if isPureTakePhotoPhrase(trimmed) {
            return .takeAndSavePhoto(prompt: trimmed)
        }

        let normalized = normalizeForMatching(trimmed)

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
