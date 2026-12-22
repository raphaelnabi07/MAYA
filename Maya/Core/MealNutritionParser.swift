import Foundation

struct ParsedMealNutrition: Equatable, Sendable {
    let name: String
    let mealType: String
    let calories: Int
    let proteinGrams: Int
    let carbsGrams: Int
    let fatGrams: Int
    let ingredientsSummary: String
    let spokenSummary: String
}

enum MealNutritionParser {
    /// Parses Gemini's structured JSON (or key-value fallback) nutrition response into a clean MealEntry payload.
    static func parse(from rawText: String, now: Date = Date()) -> ParsedMealNutrition {
        let defaultType = inferredMealType(for: now)

        if let json = extractJSONDictionary(from: rawText) {
            let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let mealType = (json["meal_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let calories = intValue(json["calories"])
            let protein = intValue(json["protein_g"])
            let carbs = intValue(json["carbs_g"])
            let fat = intValue(json["fat_g"])
            let ingredients = (json["ingredients"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let spoken = (json["spoken_summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let finalName = name.isEmpty ? "Repas photographié" : name
            let finalType = mealType.isEmpty ? defaultType : mealType
            let finalSpoken = spoken.isEmpty
                ? "\(finalName), environ \(calories) kilocalories, \(protein) grammes de protéines. Enregistré dans ta catégorie Repas."
                : spoken

            return ParsedMealNutrition(
                name: finalName,
                mealType: finalType,
                calories: max(0, calories),
                proteinGrams: max(0, protein),
                carbsGrams: max(0, carbs),
                fatGrams: max(0, fat),
                ingredientsSummary: ingredients,
                spokenSummary: finalSpoken
            )
        }

        // Graceful fallback if the model answered in plain French prose
        let clean = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let kcal = firstNumber(matching: #"(\d{2,4})\s*(?:kcal|kilocalories|calories)"#, in: clean) ?? 0
        let protein = firstNumber(matching: #"(\d{1,3})\s*g(?:rammes?)?\s*(?:de\s*)?prot"#, in: clean) ?? 0
        let carbs = firstNumber(matching: #"(\d{1,3})\s*g(?:rammes?)?\s*(?:de\s*)?gluc"#, in: clean) ?? 0
        let fat = firstNumber(matching: #"(\d{1,3})\s*g(?:rammes?)?\s*(?:de\s*)?lip"#, in: clean) ?? 0

        return ParsedMealNutrition(
            name: TextProcessing.makeConversationTitle(from: clean.isEmpty ? "Repas photographié" : clean, maxLength: 42),
            mealType: defaultType,
            calories: kcal,
            proteinGrams: protein,
            carbsGrams: carbs,
            fatGrams: fat,
            ingredientsSummary: "",
            spokenSummary: clean.isEmpty ? "Repas enregistré dans ta catégorie Repas." : clean
        )
    }

    static func inferredMealType(for date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<11: return "Petit-déjeuner"
        case 11..<15: return "Déjeuner"
        case 18..<23: return "Dîner"
        default: return "Collation"
        }
    }

    private static func extractJSONDictionary(from raw: String) -> [String: Any]? {
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let data = cleaned.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return dict
        }

        if let start = cleaned.firstIndex(of: "{"),
           let end = cleaned.lastIndex(of: "}"),
           start < end {
            let slice = String(cleaned[start...end])
            if let data = slice.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return dict
            }
        }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let n = raw as? Int { return n }
        if let d = raw as? Double { return Int(round(d)) }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String {
            let digits = s.filter { $0.isNumber }
            return Int(digits) ?? 0
        }
        return 0
    }

    private static func firstNumber(matching pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsRange = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }
}
