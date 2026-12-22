import SwiftData
import SwiftUI
import UIKit

@main
struct MayaApp: App {
    @StateObject private var controller = MayaAssistantController.shared
    private let modelContainer: ModelContainer

    init() {
        do {
            let schema = Schema([
                Conversation.self,
                Message.self,
                MayaNote.self,
                MayaMemory.self,
                VoiceProfile.self,
                MealEntry.self,
                SavedSpot.self,
                HabitEntry.self,
                SavedPlace.self
            ])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            self.modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Impossible d'initialiser la base SwiftData : \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            MayaRootView(
                controller: controller,
                settings: controller.settings,
                modelContext: modelContainer.mainContext
            )
        }
        .modelContainer(modelContainer)
    }
}

private struct MayaRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var controller: MayaAssistantController
    @ObservedObject var settings: AppSettings
    let modelContext: ModelContext

    var body: some View {
        HomeView(controller: controller)
            .preferredColorScheme(settings.themeMode.colorScheme)
            .tint(Color.mayaAccent)
            .onAppear {
                controller.attachModelContext(modelContext)
                controller.configureGlassesOnLaunch()
                MayaShortcutsProvider.updateAppShortcutParameters()
                Task { @MainActor in
                    await controller.ensureAutoStandbyIfAllowed()
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task { @MainActor in
                        await controller.ensureAutoStandbyIfAllowed()
                    }
                }
            }
            .onOpenURL { url in
                Task { @MainActor in
                    await controller.handleOpenURL(url)
                }
            }
    }
}

extension Color {
    /// Boreal Emerald adaptive accent (matching AppIcon 4E in both OLED Dark and iOS Light).
    static let mayaAccent = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.063, green: 0.725, blue: 0.506, alpha: 1.0) // #10B981
            : UIColor(red: 0.020, green: 0.588, blue: 0.412, alpha: 1.0) // #059669
    })

    /// Backward-compatible alias for the primary adaptive accent.
    static let mayaCyan = Color.mayaAccent

    /// Native iOS system grouped background (#000000 in Dark OLED, #F2F2F7 in Light).
    static let mayaBackground = Color(UIColor.systemGroupedBackground)

    /// Native iOS card surface (#1C1C1E in Dark, #FFFFFF in Light).
    static let mayaCard = Color(UIColor.secondarySystemGroupedBackground)

    /// Native iOS nested surface (#262629 in Dark, #F2F2F7 in Light).
    static let mayaCardSub = Color(UIColor.tertiarySystemGroupedBackground)

    /// Crisp iOS hairline separator border.
    static let mayaCardBorder = Color(UIColor.separator).opacity(0.45)
}
