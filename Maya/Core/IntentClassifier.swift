import Foundation

enum PhotoCommand: Equatable, Sendable {
    case lastGalleryPhoto
    case liveCamera
}

enum UserIntent: Equatable, Sendable {
    case closeConversation
    case photoQuestion(command: PhotoCommand, prompt: String)
    case textQuestion(prompt: String)
}

enum IntentClassifier {
    private static let exactStopPhrases: Set<String> = [
        "stop",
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

    private static let cameraTriggers: [String] = [
        "devant moi",
        "en face de moi",
        "ce que je vois",
        "ce que je regarde",
        "prends une photo",
        "prendre une photo",
        "regarde autour de moi"
    ]

    static func classify(_ transcript: String) -> UserIntent {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .textQuestion(prompt: "")
        }

        if isStopPhrase(trimmed) {
            return .closeConversation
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
