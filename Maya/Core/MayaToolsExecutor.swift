import Foundation
import SwiftData

@MainActor
protocol MayaToolsExecuting: AnyObject {
    func execute(_ call: AIToolCall) async -> String
    func buildMemoryContextSummary(
        excludingConversationID: UUID?,
        activeSpeaker: SpeakerIdentificationResult?
    ) -> String
}

extension MayaToolsExecuting {
    func buildMemoryContextSummary(
        excludingConversationID: UUID?,
        activeSpeaker: SpeakerIdentificationResult?
    ) -> String {
        ""
    }
}

@MainActor
final class MayaToolsExecutor: MayaToolsExecuting {
    private let settings: AppSettings
    private let locationService: LocationProviding
    private let calendarService: CalendarRemindersProviding
    private let alarmService: AlarmTimerProviding
    private let contactsService: ContactsAndActionsProviding
    private let fitbitService: FitbitProviding
    private let audioRouteProvider: @MainActor () -> String

    private var modelContext: ModelContext?

    init(
        settings: AppSettings,
        locationService: LocationProviding,
        calendarService: CalendarRemindersProviding,
        alarmService: AlarmTimerProviding,
        contactsService: ContactsAndActionsProviding,
        fitbitService: FitbitProviding,
        audioRouteProvider: @escaping @MainActor () -> String
    ) {
        self.settings = settings
        self.locationService = locationService
        self.calendarService = calendarService
        self.alarmService = alarmService
        self.contactsService = contactsService
        self.fitbitService = fitbitService
        self.audioRouteProvider = audioRouteProvider
    }

    func attachModelContext(_ context: ModelContext) {
        self.modelContext = context
    }

    func execute(_ call: AIToolCall) async -> String {
        do {
            switch call.name {
            case "get_current_location":
                let snap = try await locationService.fetchCurrentLocation()
                return "Position actuelle : \(snap.formattedAddress) (lat: \(String(format: "%.4f", snap.latitude)), lon: \(String(format: "%.4f", snap.longitude)))."

            case "get_calendar_events":
                let days = call.intArg("days_ahead") ?? 1
                let events = try await calendarService.fetchEvents(daysAhead: days)
                if events.isEmpty {
                    return "Aucun événement dans le calendrier sur les \(days) prochain(s) jour(s)."
                }
                let df = Self.frenchDateTimeFormatter()
                let lines = events.prefix(15).map { ev -> String in
                    let loc = ev.location.map { " à \($0)" } ?? ""
                    return "- \(ev.title) : \(df.string(from: ev.startDate))\(loc)"
                }
                return "Événements trouvés :\n" + lines.joined(separator: "\n")

            case "create_calendar_event":
                let title = call.stringArg("title")
                let startRaw = call.stringArg("start_iso")
                guard !title.isEmpty, let start = CalendarRemindersService.parseFlexibleDate(startRaw) else {
                    return "Impossible de créer l'événement : titre ou date (\(startRaw)) invalide."
                }
                let duration = call.intArg("duration_minutes") ?? 60
                let location = call.stringArg("location")
                let notes = call.stringArg("notes")
                let created = try await calendarService.createEvent(
                    title: title,
                    startDate: start,
                    durationMinutes: duration,
                    location: location.isEmpty ? nil : location,
                    notes: notes.isEmpty ? nil : notes
                )
                let df = Self.frenchDateTimeFormatter()
                return "Événement ajouté au calendrier : « \(created.title) » le \(df.string(from: created.startDate))."

            case "get_reminders":
                let includeDone = call.boolArg("include_completed")
                let reminders = try await calendarService.fetchReminders(includeCompleted: includeDone)
                if reminders.isEmpty {
                    return "Aucun rappel en cours."
                }
                let df = Self.frenchDateTimeFormatter()
                let lines = reminders.map { rem -> String in
                    let dueStr = rem.dueDate.map { " (échéance : \(df.string(from: $0)))" } ?? ""
                    return "- \(rem.title)\(dueStr)"
                }
                return "Rappels :\n" + lines.joined(separator: "\n")

            case "create_reminder":
                let title = call.stringArg("title")
                guard !title.isEmpty else { return "Titre du rappel manquant." }
                let dueRaw = call.stringArg("due_iso")
                let dueDate = dueRaw.isEmpty ? nil : CalendarRemindersService.parseFlexibleDate(dueRaw)
                let notes = call.stringArg("notes")
                let created = try await calendarService.createReminder(
                    title: title,
                    dueDate: dueDate,
                    notes: notes.isEmpty ? nil : notes
                )
                return "Rappel créé dans Apple Rappels : « \(created.title) »."

            case "create_note":
                return createNote(title: call.stringArg("title"), body: call.stringArg("body"))

            case "search_notes":
                return searchNotes(query: call.stringArg("query"))

            case "delete_note":
                return deleteNote(titleQuery: call.stringArg("title_query"))

            case "set_timer":
                let seconds = call.intArg("seconds") ?? 0
                let label = call.stringArg("label")
                let fireDate = try await alarmService.scheduleTimer(seconds: seconds, label: label)
                let tf = Self.frenchTimeFormatter()
                return "Minuteur programmé pour \(seconds) secondes (sonnera à \(tf.string(from: fireDate)))."

            case "set_alarm":
                guard let hour = call.intArg("hour"), let minute = call.intArg("minute") else {
                    return "Heure ou minute invalide pour le réveil."
                }
                let label = call.stringArg("label")
                let useShortcut = call.boolArg("use_clock_shortcut")
                let timeText = String(format: "%02d:%02d", hour, minute)

                let fireDate = try await alarmService.scheduleLocalAlarm(hour: hour, minute: minute, label: label)
                var shortcutNote = ""
                if useShortcut && !settings.alarmShortcutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let launched = await alarmService.runAppleShortcut(
                        name: settings.alarmShortcutName,
                        inputText: timeText
                    )
                    if launched {
                        shortcutNote = " Le raccourci Horloge « \(settings.alarmShortcutName) » a aussi été lancé."
                    }
                }
                let df = Self.frenchDateTimeFormatter()
                return "Alerte réveil programmée pour \(df.string(from: fireDate)).\(shortcutNote)"

            case "run_apple_shortcut":
                let name = call.stringArg("shortcut_name")
                let input = call.stringArg("input_text")
                let ok = await alarmService.runAppleShortcut(name: name, inputText: input.isEmpty ? nil : input)
                return ok
                    ? "Raccourci iOS « \(name) » déclenché."
                    : "Impossible d'ouvrir le raccourci « \(name) ». Vérifie qu'il existe dans l'app Raccourcis."

            case "get_fitbit_health":
                let date = call.stringArg("date")
                let summary = try await fitbitService.fetchHealthSummary(
                    date: date.isEmpty ? "today" : date,
                    clientID: settings.fitbitClientID
                )
                return summary.formattedSummary

            case "search_contacts":
                let query = call.stringArg("query")
                let matches = try await contactsService.searchContacts(query: query)
                if matches.isEmpty {
                    return "Aucun contact trouvé pour « \(query) »."
                }
                let lines = matches.map { c -> String in
                    let phones = c.phoneNumbers.isEmpty ? "aucun téléphone" : c.phoneNumbers.joined(separator: ", ")
                    let emails = c.emails.isEmpty ? "" : " | email : \(c.emails.joined(separator: ", "))"
                    return "- \(c.fullName) : \(phones)\(emails)"
                }
                return "Contacts trouvés :\n" + lines.joined(separator: "\n")

            case "trigger_phone_action":
                let action = call.stringArg("action").lowercased()
                let target = call.stringArg("target")
                let body = call.stringArg("message_body")
                switch action {
                case "call":
                    let ok = await contactsService.openPhoneCall(phoneNumber: target)
                    return ok ? "Appel lancé vers \(target)." : "Impossible de lancer l'appel vers \(target)."
                case "sms":
                    let ok = await contactsService.openSMS(phoneNumber: target, messageBody: body.isEmpty ? nil : body)
                    return ok ? "Message SMS préparé pour \(target)." : "Impossible d'ouvrir Messages pour \(target)."
                case "maps":
                    let ok = await contactsService.openMapsDirections(destination: target)
                    return ok ? "Itinéraire Apple Plans ouvert vers \(target)." : "Impossible d'ouvrir Plans vers \(target)."
                default:
                    return "Action inconnue : \(action). Utilise call, sms ou maps."
                }

            case "get_device_status":
                let status = contactsService.getDeviceStatus(audioRoute: audioRouteProvider())
                let bat = status.batteryPercent.map { "\($0) % (\(status.batteryStateDescription))" } ?? "indisponible"
                return "Date/heure : \(status.localDateTimeFormatted) | Batterie iPhone : \(bat) | Audio : \(status.audioRoute)."

            case "save_memory":
                return saveMemory(
                    fact: call.stringArg("fact"),
                    category: call.stringArg("category"),
                    speakerName: call.stringArg("speaker_name")
                )

            case "recall_memories":
                return recallMemories(
                    query: call.stringArg("query"),
                    speakerName: call.stringArg("speaker_name")
                )

            case "forget_memory":
                return forgetMemory(query: call.stringArg("query"))

            case "search_conversation_history":
                return searchConversationHistory(query: call.stringArg("query"))

            default:
                return "Outil non reconnu : \(call.name)."
            }
        } catch {
            return "Erreur lors de l'action \(call.name) : \(error.localizedDescription)"
        }
    }

    // MARK: - SwiftData Notes CRUD

    private func createNote(title: String, body: String) -> String {
        guard let context = modelContext else {
            return "Le stockage des notes n'est pas initialisé."
        }
        let cleanTitle = title.isEmpty ? TextProcessing.makeConversationTitle(from: body, maxLength: 36) : title
        let note = MayaNote(title: cleanTitle, body: body)
        context.insert(note)
        try? context.save()
        return "Note enregistrée : « \(cleanTitle) »."
    }

    private func searchNotes(query: String) -> String {
        guard let context = modelContext else {
            return "Le stockage des notes n'est pas initialisé."
        }
        let descriptor = FetchDescriptor<MayaNote>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        let allNotes = (try? context.fetch(descriptor)) ?? []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let filtered: [MayaNote]
        if trimmed.isEmpty {
            filtered = Array(allNotes.prefix(10))
        } else {
            filtered = allNotes.filter {
                $0.title.localizedCaseInsensitiveContains(trimmed) ||
                $0.body.localizedCaseInsensitiveContains(trimmed)
            }
        }

        if filtered.isEmpty {
            return trimmed.isEmpty ? "Aucune note enregistrée." : "Aucune note ne correspond à « \(trimmed) »."
        }

        let lines = filtered.prefix(10).map { "- \($0.title) : \($0.body)" }
        return "Notes Maya :\n" + lines.joined(separator: "\n")
    }

    private func deleteNote(titleQuery: String) -> String {
        guard let context = modelContext else {
            return "Le stockage des notes n'est pas initialisé."
        }
        let trimmed = titleQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Précise le titre de la note à supprimer." }

        let allNotes = (try? context.fetch(FetchDescriptor<MayaNote>())) ?? []
        guard let match = allNotes.first(where: {
            $0.title.localizedCaseInsensitiveContains(trimmed) ||
            $0.body.localizedCaseInsensitiveContains(trimmed)
        }) else {
            return "Aucune note trouvée pour « \(trimmed) »."
        }

        let deletedTitle = match.title
        context.delete(match)
        try? context.save()
        return "Note « \(deletedTitle) » supprimée."
    }

    // MARK: - Persistent Cross-Session Memory & Speaker Context

    func buildMemoryContextSummary(
        excludingConversationID: UUID?,
        activeSpeaker: SpeakerIdentificationResult? = nil
    ) -> String {
        guard let context = modelContext else { return "" }
        var sections: [String] = []

        if let speaker = activeSpeaker {
            let rel = speaker.relationship.isEmpty ? "" : " (\(speaker.relationship))"
            sections.append("Interlocuteur vocal identifié en ce moment : \(speaker.name)\(rel) — confiance \(speaker.confidencePercent) %.")
        }

        let voiceDescriptor = FetchDescriptor<VoiceProfile>(sortBy: [SortDescriptor(\.name)])
        let enrolledVoices = (try? context.fetch(voiceDescriptor)) ?? []
        if !enrolledVoices.isEmpty {
            let people = enrolledVoices.map { p in
                p.relationship.isEmpty ? p.name : "\(p.name) (\(p.relationship))"
            }
            sections.append("Voix enregistrées dans Maya : " + people.joined(separator: ", ") + ".")
        }

        let memDescriptor = FetchDescriptor<MayaMemory>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let memories = (try? context.fetch(memDescriptor)) ?? []
        if !memories.isEmpty {
            // Prioritize memories linked to the currently recognized speaker first, then general memories.
            let prioritized: [MayaMemory]
            if let speakerName = activeSpeaker?.name, !speakerName.isEmpty {
                let forSpeaker = memories.filter { $0.speakerName.caseInsensitiveCompare(speakerName) == .orderedSame }
                let others = memories.filter { $0.speakerName.caseInsensitiveCompare(speakerName) != .orderedSame }
                prioritized = Array((forSpeaker + others).prefix(30))
            } else {
                prioritized = Array(memories.prefix(30))
            }

            let lines = prioritized.map { mem -> String in
                let who = mem.speakerName.isEmpty ? "" : "[\(mem.speakerName)] "
                let cat = mem.category.isEmpty || mem.category == "général" ? "" : "(\(mem.category)) "
                return "- \(who)\(cat)\(mem.fact)"
            }
            sections.append("Mémoire longue durée :\n" + lines.joined(separator: "\n"))
        }

        let convDescriptor = FetchDescriptor<Conversation>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        let conversations = (try? context.fetch(convDescriptor)) ?? []
        let recentPast = conversations.filter { $0.id != excludingConversationID && !$0.messages.isEmpty }.prefix(8)
        if !recentPast.isEmpty {
            let summaries = recentPast.compactMap { conv -> String? in
                let sorted = conv.sortedMessages
                guard let firstUser = sorted.first(where: { $0.role == .user }) else { return nil }
                let lastAssistant = sorted.last(where: { $0.role == .assistant })
                let userSnippet = String(firstUser.content.prefix(90))
                if let reply = lastAssistant {
                    let replySnippet = String(reply.content.prefix(110))
                    return "- Q: « \(userSnippet) » -> R: « \(replySnippet) »"
                }
                return "- Q: « \(userSnippet) »"
            }
            if !summaries.isEmpty {
                sections.append("Requêtes récentes des sessions précédentes :\n" + summaries.joined(separator: "\n"))
            }
        }

        return sections.joined(separator: "\n\n")
    }

    private func saveMemory(fact: String, category: String, speakerName: String) -> String {
        guard let context = modelContext else {
            return "La mémoire n'est pas initialisée."
        }
        let cleaned = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return "Information à mémoriser vide."
        }

        let cleanCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSpeaker = speakerName.trimmingCharacters(in: .whitespacesAndNewlines)

        let existing = (try? context.fetch(FetchDescriptor<MayaMemory>())) ?? []
        if existing.contains(where: {
            $0.fact.caseInsensitiveCompare(cleaned) == .orderedSame &&
            $0.speakerName.caseInsensitiveCompare(cleanSpeaker) == .orderedSame
        }) {
            return "Déjà mémorisé : « \(cleaned) »."
        }

        let memory = MayaMemory(
            fact: cleaned,
            category: cleanCat.isEmpty ? "général" : cleanCat,
            speakerName: cleanSpeaker
        )
        context.insert(memory)
        try? context.save()
        let suffix = cleanSpeaker.isEmpty ? "" : " (pour \(cleanSpeaker))"
        return "Mémorisé\(suffix) : « \(cleaned) »."
    }

    private func recallMemories(query: String, speakerName: String) -> String {
        guard let context = modelContext else {
            return "La mémoire n'est pas initialisée."
        }
        let descriptor = FetchDescriptor<MayaMemory>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let allMemories = (try? context.fetch(descriptor)) ?? []
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSpeaker = speakerName.trimmingCharacters(in: .whitespacesAndNewlines)

        var filtered = allMemories
        if !trimmedSpeaker.isEmpty {
            filtered = filtered.filter {
                $0.speakerName.localizedCaseInsensitiveContains(trimmedSpeaker) ||
                $0.fact.localizedCaseInsensitiveContains(trimmedSpeaker)
            }
        }
        if !trimmedQuery.isEmpty {
            filtered = filtered.filter {
                $0.fact.localizedCaseInsensitiveContains(trimmedQuery) ||
                $0.category.localizedCaseInsensitiveContains(trimmedQuery)
            }
        }

        if filtered.isEmpty {
            return trimmedQuery.isEmpty && trimmedSpeaker.isEmpty
                ? "Aucun souvenir enregistré."
                : "Aucun souvenir trouvé pour cette recherche."
        }

        let lines = filtered.prefix(25).map { mem -> String in
            let who = mem.speakerName.isEmpty ? "" : "[\(mem.speakerName)] "
            return "- \(who)\(mem.fact)"
        }
        return "Souvenirs enregistrés :\n" + lines.joined(separator: "\n")
    }

    private func forgetMemory(query: String) -> String {
        guard let context = modelContext else {
            return "La mémoire n'est pas initialisée."
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Précise ce que je dois oublier."
        }

        let allMemories = (try? context.fetch(FetchDescriptor<MayaMemory>())) ?? []
        let matches = allMemories.filter {
            $0.fact.localizedCaseInsensitiveContains(trimmed) ||
            $0.speakerName.localizedCaseInsensitiveContains(trimmed)
        }
        guard !matches.isEmpty else {
            return "Aucun souvenir trouvé correspondant à « \(trimmed) »."
        }

        for item in matches {
            context.delete(item)
        }
        try? context.save()
        return matches.count == 1
            ? "Souvenir oublié : « \(matches[0].fact) »."
            : "\(matches.count) souvenirs oubliés concernant « \(trimmed) »."
    }

    private func searchConversationHistory(query: String) -> String {
        guard let context = modelContext else {
            return "L'historique n'est pas initialisé."
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Précise un mot-clé à rechercher dans l'historique."
        }

        let descriptor = FetchDescriptor<Conversation>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        let conversations = (try? context.fetch(descriptor)) ?? []
        let df = Self.frenchDateTimeFormatter()

        var hits: [String] = []
        for conv in conversations {
            let matchingMsgs = conv.sortedMessages.filter {
                $0.content.localizedCaseInsensitiveContains(trimmed)
            }
            if !matchingMsgs.isEmpty || conv.title.localizedCaseInsensitiveContains(trimmed) {
                let snippet = matchingMsgs.first.map { String($0.content.prefix(120)) } ?? conv.previewText
                hits.append("- [\(df.string(from: conv.updatedAt))] \(conv.title) : « \(snippet) »")
                if hits.count >= 8 { break }
            }
        }

        if hits.isEmpty {
            return "Aucune conversation passée trouvée pour « \(trimmed) »."
        }
        return "Extraits de conversations passées :\n" + hits.joined(separator: "\n")
    }

    private static func frenchDateTimeFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }

    private static func frenchTimeFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }
}
