import Foundation

enum TextProcessing {
    /// Returns true if the AI reply ends with a question mark (ignoring trailing spaces, quotes, brackets, or emojis).
    static func endsWithQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let ignorableTrailing = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "\"'«»”’)]*_~`"))

        var index = trimmed.endIndex
        while index > trimmed.startIndex {
            index = trimmed.index(before: index)
            let char = trimmed[index]
            if char == "?" {
                return true
            }
            let isIgnorable = char.unicodeScalars.allSatisfy { scalar in
                ignorableTrailing.contains(scalar) || scalar.properties.isEmojiPresentation
            }
            if !isIgnorable {
                return false
            }
        }
        return false
    }

    /// Cleans markdown syntax so Apple / ElevenLabs TTS reads the reply naturally.
    static func cleanForSpeech(_ text: String) -> String {
        var result = text
        // Remove fenced code block markers
        result = result.replacingOccurrences(of: "```", with: "")
        // Remove markdown headings at line starts
        if let headingRegex = try? NSRegularExpression(pattern: #"(?m)^#{1,6}\s+"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = headingRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        // Convert markdown links [label](url) -> label
        if let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = linkRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1")
        }
        // Remove bullet markers at line starts
        if let bulletRegex = try? NSRegularExpression(pattern: #"(?m)^\s*[-*•]\s+"#) {
            let range = NSRange(result.startIndex..., in: result)
            result = bulletRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        // Remove emphasis characters
        for token in ["**", "__", "`", "*", "_"] {
            result = result.replacingOccurrences(of: token, with: "")
        }
        // Collapse excessive newlines into pauses
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Builds a short conversation title from the first user prompt.
    static func makeConversationTitle(from prompt: String, maxLength: Int = 48) -> String {
        let singleLine = prompt
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "Conversation" }
        if singleLine.count <= maxLength {
            return singleLine
        }
        let endIdx = singleLine.index(singleLine.startIndex, offsetBy: maxLength - 1)
        return String(singleLine[..<endIdx]).trimmingCharacters(in: .whitespaces) + "…"
    }
}
