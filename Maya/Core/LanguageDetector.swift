import Foundation
import NaturalLanguage

enum SupportedSpokenLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto = "auto"
    case french = "français"
    case english = "anglais"
    case spanish = "espagnol"
    case german = "allemand"
    case italian = "italien"
    case portuguese = "portugais"
    case japanese = "japonais"
    case arabic = "arabe"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .french: return "Français"
        case .english: return "Anglais"
        case .spanish: return "Espagnol"
        case .german: return "Allemand"
        case .italian: return "Italien"
        case .portuguese: return "Portugais"
        case .japanese: return "Japonais"
        case .arabic: return "Arabe"
        }
    }

    var shortCode: String {
        switch self {
        case .auto: return "AUTO"
        case .french: return "FR"
        case .english: return "EN"
        case .spanish: return "ES"
        case .german: return "DE"
        case .italian: return "IT"
        case .portuguese: return "PT"
        case .japanese: return "JA"
        case .arabic: return "AR"
        }
    }

    var speechLocaleIdentifier: String? {
        switch self {
        case .auto: return nil
        case .french: return "fr-FR"
        case .english: return "en-US"
        case .spanish: return "es-ES"
        case .german: return "de-DE"
        case .italian: return "it-IT"
        case .portuguese: return "pt-BR"
        case .japanese: return "ja-JP"
        case .arabic: return "ar-SA"
        }
    }

    var speechLocale: Locale {
        if let id = speechLocaleIdentifier {
            return Locale(identifier: id)
        }
        return Locale(identifier: "fr-FR")
    }

    static var selectableTargets: [SupportedSpokenLanguage] {
        allCases.filter { $0 != .auto }
    }
}

enum LanguageDetector {
    /// Detects the spoken language of a transcript using Apple's on-device NaturalLanguage framework.
    static func detectLanguage(in text: String) -> SupportedSpokenLanguage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)

        guard let (dominant, confidence) = hypotheses.max(by: { $0.value < $1.value }) else {
            return nil
        }

        let minConfidence = trimmed.count < 16 ? 0.55 : 0.42
        guard confidence >= minConfidence else { return nil }

        return mapNLLanguage(dominant)
    }

    /// Resolves bidirectional translation automatically:
    /// - If listening in Auto mode with target French, foreign speech -> French, and French speech -> English (or secondary).
    /// - If an explicit target != detected source, translates straight to target.
    static func resolveTranslationTarget(
        detectedSource: SupportedSpokenLanguage?,
        configuredTarget: SupportedSpokenLanguage,
        fallbackOtherLanguage: SupportedSpokenLanguage = .english
    ) -> SupportedSpokenLanguage {
        let target = configuredTarget == .auto ? .french : configuredTarget
        guard let detected = detectedSource, detected != .auto else {
            return target
        }
        if detected == target {
            return target == .french ? fallbackOtherLanguage : .french
        }
        return target
    }

    /// Parses source and target languages from a French voice request
    /// (e.g. "traduis de l'espagnol vers le français", "mode traducteur en anglais", "traduis ce que j'entends").
    static func parseLanguagePair(from normalizedText: String) -> (source: SupportedSpokenLanguage, target: SupportedSpokenLanguage) {
        let langKeywords: [(keyword: String, lang: SupportedSpokenLanguage)] = [
            ("anglais", .english),
            ("english", .english),
            ("espagnol", .spanish),
            ("allemand", .german),
            ("italien", .italian),
            ("portugais", .portuguese),
            ("japonais", .japanese),
            ("arabe", .arabic),
            ("francais", .french)
        ]

        // Look for explicit "de/du/depuis <source> vers/en <target>"
        var detectedSource: SupportedSpokenLanguage = .auto
        var detectedTarget: SupportedSpokenLanguage = .french

        for (kw, lang) in langKeywords {
            if normalizedText.contains("de l \(kw)") ||
               normalizedText.contains("du \(kw)") ||
               normalizedText.contains("depuis l \(kw)") ||
               normalizedText.contains("depuis le \(kw)") ||
               normalizedText.contains("de \(kw)") {
                detectedSource = lang
            }
            if normalizedText.contains("en \(kw)") ||
               normalizedText.contains("vers le \(kw)") ||
               normalizedText.contains("vers l \(kw)") {
                detectedTarget = lang
            }
        }

        // If user asked "traduis ce que j'entends" with no explicit source/target, use Auto -> Français
        return (detectedSource, detectedTarget)
    }

    private static func mapNLLanguage(_ lang: NLLanguage) -> SupportedSpokenLanguage? {
        switch lang {
        case .french: return .french
        case .english: return .english
        case .spanish: return .spanish
        case .german: return .german
        case .italian: return .italian
        case .portuguese: return .portuguese
        case .japanese: return .japanese
        case .arabic: return .arabic
        default: return nil
        }
    }
}
