import Foundation

struct WakeWordMatch: Equatable, Sendable {
    let matchedToken: String
    let remainingPrompt: String

    var hasPrompt: Bool {
        !remainingPrompt.isEmpty
    }
}

enum WakeWordDetector {
    /// Primary wake word and phonetic variants frequently produced by Apple fr-FR ASR.
    static let acceptedVariants: [String] = [
        "maya",
        "maia",
        "mayah",
        "maiah",
        "malla",
        "m'aia",
        "mya"
    ]

    /// Hint strings passed to `SFSpeechAudioBufferRecognitionRequest.contextualStrings`.
    static let contextualHints: [String] = [
        "Maya",
        "Maïa",
        "désactive-toi",
        "Maya désactive-toi",
        "éteins-toi",
        "point",
        "merci",
        "merci Maya",
        "merci Maïa",
        "en pause",
        "stop",
        "non merci",
        "c'est tout",
        "prends une photo",
        "fais une photo",
        "analyse ce repas",
        "note ce repas",
        "mon briefing du matin",
        "enregistre cette réunion",
        "mode traducteur",
        "où est ma voiture",
        "retiens où j'ai garé ma voiture",
        "lis ce menu",
        "passe en mode coach",
        "passe en mode étude",
        "passe en mode discret",
        "j'ai bu un verre d'eau",
        "la dernière photo de ma galerie",
        "qu'est-ce qu'il y a devant moi",
        "en face de moi"
    ]

    /// Detects the wake word inside a transcript and extracts everything spoken after it.
    static func detect(in transcript: String) -> WakeWordMatch? {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Tokenize preserving UTF-16/String ranges so we can slice the original text cleanly.
        let pattern = #"[\p{L}\p{N}'’]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsString = trimmed as NSString
        let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: nsString.length))

        for match in matches {
            guard let tokenRange = Range(match.range, in: trimmed) else { continue }
            let rawToken = String(trimmed[tokenRange])
            let normalized = normalizeToken(rawToken)

            if acceptedVariants.contains(normalized) {
                let afterIndex = tokenRange.upperBound
                let rawRemaining = String(trimmed[afterIndex...])
                let cleanedRemaining = cleanRemainingPrompt(rawRemaining)
                return WakeWordMatch(matchedToken: rawToken, remainingPrompt: cleanedRemaining)
            }
        }

        return nil
    }

    static func normalizeToken(_ token: String) -> String {
        let folded = token
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'")))
        return folded
    }

    private static func cleanRemainingPrompt(_ raw: String) -> String {
        let leadingTrimSet = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",.:;!?-–—\"'«»"))
        var result = raw
        while let first = result.unicodeScalars.first, leadingTrimSet.contains(first) {
            result.unicodeScalars.removeFirst()
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
