import Foundation
import SwiftData
import XCTest
@testable import Maya

final class MayaV4FeaturesTests: XCTestCase {
    func testMealNutritionParserParsesStructuredJSONAndProseFallback() {
        let jsonInput = """
        ```json
        {"name":"Poulet grillé et riz","meal_type":"Déjeuner","calories":540,"protein_g":46,"carbs_g":58,"fat_g":12,"ingredients":"poulet, riz basmati, brocolis","spoken_summary":"Poulet grillé et riz, environ 540 calories et 46 grammes de protéines."}
        ```
        """
        let parsed = MealNutritionParser.parse(from: jsonInput)
        XCTAssertEqual(parsed.name, "Poulet grillé et riz")
        XCTAssertEqual(parsed.mealType, "Déjeuner")
        XCTAssertEqual(parsed.calories, 540)
        XCTAssertEqual(parsed.proteinGrams, 46)
        XCTAssertEqual(parsed.carbsGrams, 58)
        XCTAssertEqual(parsed.fatGrams, 12)
        XCTAssertTrue(parsed.ingredientsSummary.contains("brocolis"))

        let meal = MealEntry(
            name: parsed.name,
            mealType: parsed.mealType,
            calories: parsed.calories,
            proteinGrams: parsed.proteinGrams,
            carbsGrams: parsed.carbsGrams,
            fatGrams: parsed.fatGrams,
            ingredientsSummary: parsed.ingredientsSummary
        )
        let copyText = meal.googleHealthCopyText
        XCTAssertTrue(copyText.contains("540 kcal"))
        XCTAssertTrue(copyText.contains("Protéines : 46 g"))
        XCTAssertTrue(copyText.contains("Glucides : 58 g"))
        XCTAssertTrue(copyText.contains("Lipides : 12 g"))

        let proseInput = "C'est une salade composée d'environ 420 kcal avec 28 g de protéines, 35 g de glucides et 14 g de lipides."
        let fallback = MealNutritionParser.parse(from: proseInput)
        XCTAssertEqual(fallback.calories, 420)
        XCTAssertEqual(fallback.proteinGrams, 28)
        XCTAssertEqual(fallback.carbsGrams, 35)
        XCTAssertEqual(fallback.fatGrams, 14)
    }

    func testStreamSentenceSplitterEmitsIncrementallyAndPreservesDecimals() {
        var splitter = StreamSentenceSplitter()
        let first = splitter.append("Il fait 16.5 degrés à ")
        XCTAssertTrue(first.isEmpty)

        let second = splitter.append("Paris. Prends une veste! Tu veux ")
        XCTAssertEqual(second, ["Il fait 16.5 degrés à Paris.", "Prends une veste!"])

        let third = splitter.append("la météo de demain ?")
        XCTAssertTrue(third.isEmpty)

        let tail = splitter.finish()
        XCTAssertEqual(tail, "Tu veux la météo de demain ?")
    }

    func testUsageTrackerAccumulatesRequestsCostAndResets() {
        let suite = "maya.usage.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let tracker = UsageTracker(defaults: defaults)
        tracker.recordRequest(model: "gemini-3.5-flash-lite", inputChars: 1200, outputChars: 300)
        tracker.recordRequest(model: "gemini-3.5-flash", inputChars: 2000, outputChars: 600, hadImage: true)

        let snap = tracker.snapshot()
        XCTAssertEqual(snap.todayRequests, 2)
        XCTAssertEqual(snap.monthRequests, 2)
        XCTAssertGreaterThan(snap.monthEstimatedTokens, 800)
        XCTAssertGreaterThan(snap.monthEstimatedCostEUR, 0)
        XCTAssertEqual(snap.monthlyBudgetEUR, 9.11, accuracy: 0.01)

        tracker.reset()
        XCTAssertEqual(tracker.snapshot().monthRequests, 0)
    }

    func testV4IntentClassifierCoversAllNewCategories() {
        XCTAssertEqual(IntentClassifier.classify("Passe en mode coach"), .switchPersonalityMode(mode: .coach))
        XCTAssertEqual(IntentClassifier.classify("Mode étude s'il te plaît"), .switchPersonalityMode(mode: .study))
        XCTAssertEqual(IntentClassifier.classify("Passe en mode discret"), .switchPersonalityMode(mode: .discreet))
        XCTAssertEqual(IntentClassifier.classify("Mode rapide"), .switchPersonalityMode(mode: .fast))

        XCTAssertEqual(IntentClassifier.classify("Traduis ce que j'entends en français"), .startLiveTranslation(sourceLanguage: .auto, targetLanguage: .french))
        XCTAssertEqual(IntentClassifier.classify("Mode traducteur en anglais"), .startLiveTranslation(sourceLanguage: .auto, targetLanguage: .english))
        XCTAssertEqual(IntentClassifier.classify("Mode argumenté"), .switchPersonalityMode(mode: .detailed))
        XCTAssertEqual(IntentClassifier.classify("Quitte le mode traducteur"), .stopSpecialMode)
        XCTAssertEqual(IntentClassifier.classify("Termine la réunion"), .stopSpecialMode)

        if case .startMeetingRecording = IntentClassifier.classify("Enregistre cette réunion") {} else {
            XCTFail("Expected startMeetingRecording")
        }
        XCTAssertEqual(IntentClassifier.classify("Mon briefing du matin"), .morningBriefing)
        if case .saveCarSpot = IntentClassifier.classify("Retiens où j'ai garé ma voiture") {} else {
            XCTFail("Expected saveCarSpot")
        }
        XCTAssertEqual(IntentClassifier.classify("Où est ma voiture ?"), .findCarSpot)
        if case .mealPhotoCapture = IntentClassifier.classify("Analyse ce repas") {} else {
            XCTFail("Expected mealPhotoCapture")
        }
        if case .ocrPhotoRead = IntentClassifier.classify("Lis ce menu devant moi") {} else {
            XCTFail("Expected ocrPhotoRead")
        }
    }

    @MainActor
    func testOfflineAssistantResponderHandlesLocalQueriesAndTimers() async throws {
        let offlineErr = URLError(.notConnectedToInternet)
        XCTAssertTrue(OfflineAssistantResponder.isNetworkOfflineError(offlineErr))
        XCTAssertFalse(OfflineAssistantResponder.isNetworkOfflineError(AIServiceError.emptyResponse))

        let schema = Schema([
            Conversation.self, Message.self, MayaNote.self, MayaMemory.self,
            VoiceProfile.self, MealEntry.self, SavedSpot.self, HabitEntry.self, SavedPlace.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext

        ctx.insert(MayaNote(title: "Liste courses", body: "Café et lait"))
        ctx.insert(MayaMemory(fact: "Prend son café sans sucre"))
        ctx.insert(MealEntry(name: "Pâtes poulet", mealType: "Déjeuner", calories: 610, proteinGrams: 40))
        ctx.insert(HabitEntry(habitType: "eau", quantity: 3, unit: "verre"))
        ctx.insert(SavedSpot(label: "Voiture", address: "12 Rue de Rivoli, Paris", latitude: 48.8566, longitude: 2.3522))
        try ctx.save()

        let contacts = V4MockContacts()
        let alarms = V4MockAlarms()

        let timeReply = await OfflineAssistantResponder.answerOffline(prompt: "Quelle heure est-il ?", modelContext: ctx, contactsService: contacts, alarmService: alarms, audioRoute: "Ray-Ban Meta", dailyWaterGoal: 8)
        XCTAssertTrue(timeReply.contains("hors-ligne"))

        let batReply = await OfflineAssistantResponder.answerOffline(prompt: "Quel est mon niveau de batterie ?", modelContext: ctx, contactsService: contacts, alarmService: alarms, audioRoute: "Ray-Ban Meta", dailyWaterGoal: 8)
        XCTAssertTrue(batReply.contains("88 pour cent"))

        let carReply = await OfflineAssistantResponder.answerOffline(prompt: "Où est ma voiture ?", modelContext: ctx, contactsService: contacts, alarmService: alarms, audioRoute: "Ray-Ban Meta", dailyWaterGoal: 8)
        XCTAssertTrue(carReply.contains("Rue de Rivoli"))

        let mealReply = await OfflineAssistantResponder.answerOffline(prompt: "Mes calories repas du jour", modelContext: ctx, contactsService: contacts, alarmService: alarms, audioRoute: "Ray-Ban Meta", dailyWaterGoal: 8)
        XCTAssertTrue(mealReply.contains("610"))

        let waterReply = await OfflineAssistantResponder.answerOffline(prompt: "Combien de verres d'eau ?", modelContext: ctx, contactsService: contacts, alarmService: alarms, audioRoute: "Ray-Ban Meta", dailyWaterGoal: 8)
        XCTAssertTrue(waterReply.contains("3 verres"))

        let timerReply = await OfflineAssistantResponder.answerOffline(prompt: "Mets un minuteur de 5 minutes", modelContext: ctx, contactsService: contacts, alarmService: alarms, audioRoute: "Ray-Ban Meta", dailyWaterGoal: 8)
        XCTAssertTrue(timerReply.contains("5 minutes"))
        XCTAssertEqual(alarms.lastTimerSeconds, 300)
    }

    @MainActor
    func testV4ToolsExecutorHandlesHabitsMealsLocationRemindersMediaWhatsAppAndEmail() async throws {
        let suite = "maya.v4tools.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        let schema = Schema([
            Conversation.self, Message.self, MayaNote.self, MayaMemory.self,
            VoiceProfile.self, MealEntry.self, SavedSpot.self, HabitEntry.self, SavedPlace.self
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext
        ctx.insert(SavedPlace(name: "Maison", address: "10 Rue Victor Hugo", latitude: 48.86, longitude: 2.34))
        ctx.insert(MealEntry(name: "Omelette", mealType: "Déjeuner", calories: 380, proteinGrams: 26, carbsGrams: 4, fatGrams: 28))
        ctx.insert(SavedSpot(label: "Voiture", address: "Parking Bastille", latitude: 48.853, longitude: 2.369))
        try ctx.save()

        let contacts = V4MockContacts()
        let locRem = V4MockLocationReminder()
        let executor = MayaToolsExecutor(
            settings: settings,
            locationService: V4MockLocation(),
            calendarService: V4MockCalendar(),
            alarmService: V4MockAlarms(),
            contactsService: contacts,
            fitbitService: V4MockFitbit(),
            locationReminderService: locRem,
            audioRouteProvider: { "Ray-Ban Meta" }
        )
        executor.attachModelContext(ctx)

        let water = await executor.execute(AIToolCall(name: "log_habit", arguments: ["habit_type": "eau", "quantity": "1"]))
        XCTAssertTrue(water.contains("1 / 8"))

        let sport = await executor.execute(AIToolCall(name: "log_habit", arguments: ["habit_type": "sport", "quantity": "1"]))
        XCTAssertTrue(sport.contains("sport"))

        let habitSum = await executor.execute(AIToolCall(name: "get_habits_summary", arguments: ["days": "7"]))
        XCTAssertTrue(habitSum.contains("1 / 8"))
        XCTAssertTrue(habitSum.contains("sport sur 7 jour(s) : 1"))

        let mealsSum = await executor.execute(AIToolCall(name: "get_meals_summary", arguments: ["days": "1"]))
        XCTAssertTrue(mealsSum.contains("380 kcal"))
        XCTAssertTrue(mealsSum.contains("Omelette"))

        let geoRem = await executor.execute(AIToolCall(name: "create_location_reminder", arguments: [
            "title": "Acheter du lait",
            "place_name": "Maison",
            "on_exit": "false"
        ]))
        XCTAssertTrue(geoRem.contains("Maison"))
        XCTAssertEqual(locRem.lastPlaceName, "Maison")

        let media = await executor.execute(AIToolCall(name: "control_media", arguments: ["action": "pause"]))
        XCTAssertTrue(media.contains("pause"))

        let wa = await executor.execute(AIToolCall(name: "trigger_phone_action", arguments: [
            "action": "whatsapp",
            "target": "0600000000",
            "message_body": "J'arrive dans 5 minutes"
        ]))
        XCTAssertTrue(wa.contains("WhatsApp"))
        XCTAssertEqual(contacts.lastWhatsAppPhone, "0600000000")

        let mail = await executor.execute(AIToolCall(name: "trigger_phone_action", arguments: [
            "action": "email",
            "target": "paul@example.com",
            "subject": "Réunion",
            "message_body": "Bonjour Paul"
        ]))
        XCTAssertTrue(mail.contains("e-mail"))
        XCTAssertEqual(contacts.lastEmailRecipient, "paul@example.com")

        let spot = await executor.execute(AIToolCall(name: "find_saved_spot", arguments: ["open_maps": "true"]))
        XCTAssertTrue(spot.contains("Parking Bastille"))
        XCTAssertTrue(contacts.openedWalkingMaps)
    }

    @MainActor
    func testDefaultSilenceDelayIsFasterAt1Point15Seconds() {
        let suite = "maya.speed.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.endOfUtteranceSilence, 1.15, accuracy: 0.001)
        XCTAssertEqual(settings.personalityMode, .fast)
        XCTAssertTrue(settings.bargeInEnabled)
        XCTAssertTrue(settings.streamingVoiceEnabled)
    }
}

// MARK: - Local Mocks for v4.0 Tests

@MainActor
private final class V4MockContacts: ContactsAndActionsProviding {
    var lastWhatsAppPhone: String?
    var lastEmailRecipient: String?
    var openedWalkingMaps = false

    func searchContacts(query: String) async throws -> [ContactMatchDTO] { [] }
    func openPhoneCall(phoneNumber: String) async -> Bool { true }
    func openSMS(phoneNumber: String, messageBody: String?) async -> Bool { true }
    func openMapsDirections(destination: String) async -> Bool { true }
    func openWalkingDirections(latitude: Double, longitude: Double, label: String) async -> Bool {
        openedWalkingMaps = true
        return true
    }
    func openEmailDraft(recipient: String, subject: String, body: String) async -> Bool {
        lastEmailRecipient = recipient
        return true
    }
    func openWhatsAppDraft(phoneNumber: String, messageBody: String?) async -> Bool {
        lastWhatsAppPhone = phoneNumber
        return true
    }
    func controlMedia(action: String) -> String { "Musique mise en \(action)." }
    func getDeviceStatus(audioRoute: String) -> DeviceStatusSnapshot {
        DeviceStatusSnapshot(batteryPercent: 88, batteryStateDescription: "sur batterie", localDateTimeFormatted: "mardi 22 décembre 2026 à 18:00", audioRoute: audioRoute)
    }
}

@MainActor
private final class V4MockAlarms: AlarmTimerProviding {
    var lastTimerSeconds = 0
    func scheduleTimer(seconds: Int, label: String) async throws -> Date {
        lastTimerSeconds = seconds
        return Date().addingTimeInterval(TimeInterval(seconds))
    }
    func scheduleLocalAlarm(hour: Int, minute: Int, label: String) async throws -> Date { Date() }
    func listPendingAlerts() async -> [String] { [] }
    func cancelAllAlerts() async {}
    func runAppleShortcut(name: String, inputText: String?) async -> Bool { true }
}

@MainActor
private final class V4MockLocation: LocationProviding {
    func fetchCurrentLocation() async throws -> UserLocationSnapshot {
        UserLocationSnapshot(latitude: 48.8566, longitude: 2.3522, city: "Paris", postalCode: "75001", street: "Rue de Rivoli", country: "France")
    }
}

@MainActor
private final class V4MockLocationReminder: LocationReminderProviding {
    var lastPlaceName: String?
    func scheduleLocationReminder(title: String, placeName: String, latitude: Double, longitude: Double, radiusMeters: Double, onExit: Bool) async throws -> String {
        lastPlaceName = placeName
        return "Rappel géolocalisé créé pour \(placeName)."
    }
    func geocodeAddress(_ query: String) async throws -> (latitude: Double, longitude: Double, formatted: String) {
        (48.8566, 2.3522, query)
    }
}

@MainActor
private final class V4MockCalendar: CalendarRemindersProviding {
    func fetchEvents(daysAhead: Int) async throws -> [CalendarEventDTO] { [] }
    func createEvent(title: String, startDate: Date, durationMinutes: Int, location: String?, notes: String?) async throws -> CalendarEventDTO {
        CalendarEventDTO(title: title, startDate: startDate, endDate: startDate.addingTimeInterval(3600), isAllDay: false, location: location)
    }
    func fetchReminders(includeCompleted: Bool) async throws -> [ReminderDTO] { [] }
    func createReminder(title: String, dueDate: Date?, notes: String?) async throws -> ReminderDTO {
        ReminderDTO(title: title, dueDate: dueDate, notes: notes, isCompleted: false)
    }
}

@MainActor
private final class V4MockFitbit: FitbitProviding {
    var isConnected = false
    func connect(clientID: String, clientSecret: String?) async throws {}
    func disconnect() {}
    func fetchHealthSummary(date: String, clientID: String) async throws -> FitbitHealthSummary {
        FitbitHealthSummary(date: date, steps: 0, distanceKm: 0, caloriesBurned: 0, activeMinutes: 0, restingHeartRate: nil, sleepTotalMinutes: nil, sleepDeepMinutes: nil, sleepLightMinutes: nil, sleepRemMinutes: nil)
    }
}
