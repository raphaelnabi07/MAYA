import Foundation

/// Accumulates streamed AI text tokens and emits complete spoken sentences as early as possible
/// so TTS can begin reading sentence #1 while sentence #2 is still generating.
struct StreamSentenceSplitter: Sendable {
    private var buffer: String = ""

    mutating func append(_ chunk: String) -> [String] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(chunk)
        return extractCompleteSentences()
    }

    mutating func finish() -> String? {
        let remaining = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return remaining.isEmpty ? nil : remaining
    }

    private mutating func extractCompleteSentences() -> [String] {
        var emitted: [String] = []
        let terminators: Set<Character> = [".", "!", "?", "…"]

        while true {
            var splitIndex: String.Index?
            var idx = buffer.startIndex
            while idx < buffer.endIndex {
                let ch = buffer[idx]
                let nextIdx = buffer.index(after: idx)
                if terminators.contains(ch) {
                    // Only split if followed by whitespace or newline (avoids splitting decimals like "1,5" or "12.4")
                    if nextIdx < buffer.endIndex {
                        let nextChar = buffer[nextIdx]
                        if nextChar.isWhitespace || nextChar.isNewline {
                            let candidate = String(buffer[..<nextIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                            if candidate.count >= 8 {
                                splitIndex = nextIdx
                                break
                            }
                        }
                    }
                } else if ch == "\n" {
                    let candidate = String(buffer[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if candidate.count >= 8 {
                        splitIndex = nextIdx
                        break
                    }
                }
                idx = nextIdx
            }

            guard let cut = splitIndex else { break }
            let sentence = String(buffer[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            var remainder = String(buffer[cut...])
            while let first = remainder.first, first.isWhitespace || first.isNewline {
                remainder.removeFirst()
            }
            buffer = remainder
            if !sentence.isEmpty {
                emitted.append(sentence)
            }
        }

        return emitted
    }
}
