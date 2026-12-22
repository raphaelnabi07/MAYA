import Foundation
import SwiftData

/// Handles essential Maya queries completely locally when the iPhone has no internet connection
/// (airplane mode, underground metro, dead zone).
@MainActor
enum OfflineAssistantResponder {
    static func isNetworkOfflineError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            let offlineCodes: Set<Int> = [
                NSURLErrorNotConnectedToInternet,
                NSURLErrorNetworkConnectionLost,
                NSURLErrorCannotFindHost,
                NSURLErrorCannotConnectToHost,
                NSURLErrorDNSLookupFailed,
                NSURLErrorDataNotAllowed,
                NSURLErrorInternationalRoamingOff,
                NSURLErrorTimedOut
            ]
            return offlineCodes.contains(nsError.code)
        }
        return false
    }

    static func answerOffline(
        prompt: String,
        modelContext: ModelContext?,
        contactsService: ContactsAndActionsProviding,
        alarmService: AlarmTimerProviding,
        audioRoute: String,
        dailyWaterGoal: Int
    ) async -> String {
        let norm = IntentClassifier.normalizeForMatching(prompt)

        // 1. Time / Date
        if norm.contains("quelle heure") || norm.contains("l heure") || norm.contains("quel jour") || norm.contains("quelle date") {
            let status = contactsService.getDeviceStatus(audioRoute: audioRoute)
            return "Mode hors-ligne : nous sommes \(status.localDateTimeFormatted)."
        }

        // 2. Battery / Device
        if norm.contains("batterie") || norm.contains("pourcentage") {
            let status = contactsService.getDeviceStatus(audioRoute: audioRoute)
            let bat = status.batteryPercent.map { "\($0) pour cent (\(status.batteryStateDescription))" } ?? "indisponible"
            return "Mode hors-ligne : ta batterie est à \(bat), audio sur \(status.audioRoute)."
        }

        // 3. Local Timer ("minuteur 5 minutes")
        if norm.contains("minuteur") || norm.contains("timer") {
            if let seconds = extractDurationSeconds(from: norm), seconds > 0 {
                if let _ = try? await alarmService.scheduleTimer(seconds: seconds, label: "Minuteur Maya") {
                    let mins = seconds / 60
                    let rem = seconds % 60
                    let desc = mins > 0 ? "\(mins) minute\(mins > 1 ? "s" : "")\(rem > 0 ? " \(rem) secondes" : "")" : "\(seconds) secondes"
                    return "Mode hors-ligne : minuteur de \(desc) lancé."
                }
            }
        }

        // 4. Saved Car / Parking Spot
        if norm.contains("voiture") || norm.contains("parking") || norm.contains("gare") {
            if let ctx = modelContext {
                let spots = (try? ctx.fetch(FetchDescriptor<SavedSpot>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
                if let latest = spots.first {
                    return "Mode hors-ligne : ta voiture est enregistrée à \(latest.address)."
                }
            }
            return "Mode hors-ligne : aucune place de parking enregistrée."
        }

        // 5. Today's Meals / Calories
        if norm.contains("repas") || norm.contains("calorie") || norm.contains("mange") {
            if let ctx = modelContext {
                let startOfDay = Calendar.current.startOfDay(for: Date())
                let meals = (try? ctx.fetch(FetchDescriptor<MealEntry>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
                let todayMeals = meals.filter { $0.createdAt >= startOfDay }
                if todayMeals.isEmpty {
                    return "Mode hors-ligne : aucun repas enregistré aujourd'hui."
                }
                let totalKcal = todayMeals.reduce(0) { $0 + $1.calories }
                let totalP = todayMeals.reduce(0) { $0 + $1.proteinGrams }
                return "Mode hors-ligne : \(todayMeals.count) repas aujourd'hui pour environ \(totalKcal) kilocalories et \(totalP) grammes de protéines."
            }
        }

        // 6. Hydration / Water
        if norm.contains("eau") || norm.contains("hydratation") || norm.contains("verre") {
            if let ctx = modelContext {
                let startOfDay = Calendar.current.startOfDay(for: Date())
                let habits = (try? ctx.fetch(FetchDescriptor<HabitEntry>())) ?? []
                let glasses = habits
                    .filter { $0.createdAt >= startOfDay && $0.habitType.lowercased().contains("eau") }
                    .reduce(0.0) { $0 + $1.quantity }
                return "Mode hors-ligne : tu es à \(Int(round(glasses))) verres d'eau sur \(dailyWaterGoal) aujourd'hui."
            }
        }

        // 7. Local Notes
        if norm.contains("note") {
            if let ctx = modelContext {
                let notes = (try? ctx.fetch(FetchDescriptor<MayaNote>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
                if notes.isEmpty {
                    return "Mode hors-ligne : aucune note enregistrée."
                }
                let list = notes.prefix(3).map { "\($0.title)" }.joined(separator: ", ")
                return "Mode hors-ligne : tes dernières notes sont \(list)."
            }
        }

        // 8. Saved Memories
        if norm.contains("souvien") || norm.contains("memoire") {
            if let ctx = modelContext {
                let memories = (try? ctx.fetch(FetchDescriptor<MayaMemory>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
                if memories.isEmpty {
                    return "Mode hors-ligne : aucun souvenir enregistré."
                }
                let list = memories.prefix(3).map(\.fact).joined(separator: " ; ")
                return "Mode hors-ligne : voici tes derniers souvenirs : \(list)."
            }
        }

        return "Tu es hors-ligne. Je peux quand même te donner l'heure, la batterie, tes notes, ta mémoire, tes repas, ta voiture garée ou lancer un minuteur."
    }

    static func extractDurationSeconds(from normalizedText: String) -> Int? {
        if let mins = firstInt(pattern: #"(\d+)\s*min"#, in: normalizedText) {
            return mins * 60
        }
        if let secs = firstInt(pattern: #"(\d+)\s*sec"#, in: normalizedText) {
            return secs
        }
        if let hrs = firstInt(pattern: #"(\d+)\s*heur"#, in: normalizedText) {
            return hrs * 3600
        }
        return nil
    }

    private static func firstInt(pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsRange = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: nsRange),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }
}
