import AppIntents
import Foundation

struct ActivateMayaIntent: AppIntent {
    static var title: LocalizedStringResource = "Active Maya"
    static var description = IntentDescription("Ouvre Maya et lance l'écoute en veille.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await MayaAssistantController.shared.activateStandby()
        return .result(dialog: "Maya est en veille.")
    }
}

struct DeactivateMayaIntent: AppIntent {
    static var title: LocalizedStringResource = "Désactive Maya"
    static var description = IntentDescription("Coupe le microphone, la veille et la session audio de Maya sans ouvrir l'application.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        MayaAssistantController.shared.deactivateCompletely()
        return .result(dialog: "Maya est désactivée.")
    }
}

struct MayaShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ActivateMayaIntent(),
            phrases: [
                "Active \(.applicationName)",
                "Lance \(.applicationName)",
                "Réveille \(.applicationName)"
            ],
            shortTitle: "Active Maya",
            systemImageName: "waveform.circle.fill"
        )
        AppShortcut(
            intent: DeactivateMayaIntent(),
            phrases: [
                "Désactive \(.applicationName)",
                "Coupe \(.applicationName)",
                "Arrête \(.applicationName)"
            ],
            shortTitle: "Désactive Maya",
            systemImageName: "mic.slash.circle.fill"
        )
    }
}
