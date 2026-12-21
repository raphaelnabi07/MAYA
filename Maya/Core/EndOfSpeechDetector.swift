import Foundation

struct SpokenEndTriggerResult: Equatable, Sendable {
    let triggered: Bool
    let cleanedText: String
}

enum EndOfSpeechDetector {
    /// French determiners/prepositions that indicate "point" is a noun (e.g. "fais le point", "au point")
    /// rather than a spoken end-of-sentence command.
    private static let nounPrecedingTokens: Set<String> = [
        "le", "un", "au", "du", "ce", "mon", "ton", "son",
        "de", "bon", "rond", "quel", "chaque", "tout", "dernier", "premier"
    ]

    /// Detects if the user ended their utterance by speaking "point" (e.g. "quel temps fait-il point").
    /// Strips the trailing spoken "point" and returns the clean prompt ready for fast submission.
    static func detectSpokenPoint(in transcript: String) -> SpokenEndTriggerResult {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SpokenEndTriggerResult(triggered: false, cleanedText: "")
        }

        // Match standalone trailing "point" (case-insensitive, optional trailing punctuation).
        let pattern = #"(?i)(?:^|[\s,;:–—-]+)point[\s.,!?…]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return SpokenEndTriggerResult(triggered: false, cleanedText: trimmed)
        }

        let nsRange = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: nsRange),
              let swiftRange = Range(match.range, in: trimmed) else {
            return SpokenEndTriggerResult(triggered: false, cleanedText: trimmed)
        }

        let cleaned = String(trimmed[..<swiftRange.lowerBound])
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:–—-")))

        // Avoid stripping "point" when it is grammatically a noun phrase ("fais le point", "au point", etc.).
        if let lastWord = cleaned.split(whereSeparator: { $0.isWhitespace || $0 == "'" || $0 == "’" || $0 == "-" }).last {
            let normalizedLast = String(lastWord)
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
                .lowercased()
            if nounPrecedingTokens.contains(normalizedLast) {
                return SpokenEndTriggerResult(triggered: false, cleanedText: trimmed)
            }
        }

        return SpokenEndTriggerResult(triggered: true, cleanedText: cleaned)
    }
}
