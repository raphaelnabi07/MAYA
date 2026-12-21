import SwiftData
import SwiftUI

@main
struct MayaApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var controller = MayaAssistantController.shared
    private let modelContainer: ModelContainer

    init() {
        do {
            let schema = Schema([Conversation.self, Message.self, MayaNote.self, MayaMemory.self])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            self.modelContainer = try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Impossible d'initialiser la base SwiftData : \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView(controller: controller)
                .preferredColorScheme(.dark)
                .tint(Color.mayaCyan)
                .onAppear {
                    controller.attachModelContext(modelContainer.mainContext)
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
        .modelContainer(modelContainer)
    }
}

extension Color {
    static let mayaCyan = Color(red: 0.0, green: 0.863, blue: 0.941)
    static let mayaBackground = Color(red: 0.043, green: 0.063, blue: 0.094)
    static let mayaCard = Color(red: 0.086, green: 0.118, blue: 0.165)
    static let mayaCardBorder = Color(red: 0.145, green: 0.220, blue: 0.290)
}
