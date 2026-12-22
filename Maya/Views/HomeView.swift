import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Conversation.updatedAt, order: .reverse)
    private var conversations: [Conversation]

    @ObservedObject var controller: MayaAssistantController
    @State private var showingMeals = false
    @State private var showingNotes = false
    @State private var showingCommands = false
    @State private var showingSettings = false
    @State private var pulseScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            ZStack {
                obsidianBackground

                VStack(spacing: 0) {
                    topBar
                        .padding(.horizontal, 18)
                        .padding(.top, 8)

                    if let error = controller.lastErrorMessage, !error.isEmpty {
                        errorBanner(error)
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                    }

                    Spacer(minLength: 14)

                    centerVoiceSection
                        .padding(.horizontal, 24)

                    Spacer(minLength: 18)

                    bottomConversationsDrawer
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingMeals) {
                MealsAndHealthView(controller: controller)
                    .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingNotes) {
                NotesView()
                    .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingCommands) {
                CommandsGuideView()
                    .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(controller: controller)
                    .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
        }
    }

    // MARK: - Subtle Adaptive Obsidian Aura Background

    private var obsidianBackground: some View {
        ZStack {
            Color.mayaBackground.ignoresSafeArea()
            RadialGradient(
                colors: [
                    activeAccentColor.opacity(colorScheme == .dark ? 0.14 : 0.09),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.30),
                startRadius: 10,
                endRadius: 270
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Top Bar (Standby Pill Left + Repas / Notes / Commandes / Réglages Right)

    private var topBar: some View {
        HStack(spacing: 8) {
            standbyPillButton

            Spacer()

            HStack(spacing: 7) {
                topCircleButton(
                    systemName: "fork.knife",
                    label: "Repas et suivi santé",
                    highlighted: true
                ) {
                    showingMeals = true
                }
                topCircleButton(systemName: "doc.text", label: "Notes et mémoire") {
                    showingNotes = true
                }
                topCircleButton(systemName: "command", label: "Commandes et usages") {
                    showingCommands = true
                }
                topCircleButton(systemName: "slider.horizontal.3", label: "Réglages") {
                    showingSettings = true
                }
            }
        }
    }

    private var standbyPillButton: some View {
        let isOn = controller.isStandbyEnabled
        let routeIcon = controller.audioRoute.isBluetooth ? "eyeglasses" : "wave.3.right"

        return Button {
            controller.toggleStandby()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 7, height: 7)

                Image(systemName: routeIcon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(isOn ? "Veille" : "Veille OFF")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color.mayaCard, in: Capsule())
            .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Désactiver la veille" : "Activer la veille")
    }

    private func topCircleButton(
        systemName: String,
        label: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(highlighted ? Color.mayaAccent : Color.primary)
                .frame(width: 34, height: 34)
                .background(
                    highlighted ? Color.mayaAccent.opacity(0.14) : Color.mayaCard,
                    in: Circle()
                )
                .overlay(
                    Circle().stroke(
                        highlighted ? Color.mayaAccent.opacity(0.6) : Color.mayaCardBorder,
                        lineWidth: 0.8
                    )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Center Precision Voice Ring

    private var centerVoiceSection: some View {
        VStack(spacing: 18) {
            voiceRingButton

            VStack(spacing: 7) {
                Text(headlineStatus)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)

                activeContextBadge

                Text(subtitleTranscript)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(minHeight: 38, alignment: .top)
            }
        }
    }

    @ViewBuilder
    private var activeContextBadge: some View {
        switch controller.specialMode {
        case .meetingRecording(let startedAt):
            Button {
                controller.stopSpecialModeFromUI()
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 6, height: 6)
                    Text("Réunion · ")
                    Text(startedAt, style: .timer)
                        .monospacedDigit()
                    Text("· Terminer")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.red.opacity(0.15), in: Capsule())
                .overlay(Capsule().stroke(Color.red.opacity(0.35), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

        case .liveTranslation(let targetLanguage):
            Button {
                controller.stopSpecialModeFromUI()
            } label: {
                Label("Traducteur → \(targetLanguage) · Quitter", systemImage: "globe")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.blue.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(Color.blue.opacity(0.35), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

        case .none:
            HStack(spacing: 6) {
                if let speaker = controller.recognizedSpeaker {
                    Label("Voix : \(speaker.displayBadge)", systemImage: "person.wave.2")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.mayaAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.mayaAccent.opacity(0.12), in: Capsule())
                }

                if controller.settings.personalityMode != .fast {
                    Text("Mode \(controller.settings.personalityMode.displayName)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.mayaCard, in: Capsule())
                        .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 0.7))
                }

                if controller.isOfflineFallbackActive {
                    Label("Hors-ligne", systemImage: "wifi.slash")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }
            }
        }
    }

    private var voiceRingButton: some View {
        let isActive = controller.phase.isConversationActive || controller.specialMode.isActive
        let shouldPulse = isActive || controller.phase == .standby
        let ringAccent = activeAccentColor

        return Button {
            if controller.specialMode.isActive {
                controller.stopSpecialModeFromUI()
            } else {
                controller.toggleConversationFromTrigger()
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(ringAccent.opacity(shouldPulse ? 0.42 : 0.14), lineWidth: 1)
                    .frame(width: 146, height: 146)
                    .scaleEffect(shouldPulse ? pulseScale : 1.0)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                            pulseScale = 1.06
                        }
                    }

                Circle()
                    .fill(Color.mayaCard)
                    .frame(width: 118, height: 118)
                    .overlay(Circle().stroke(Color.mayaCardBorder, lineWidth: 0.8))

                Circle()
                    .fill(ringAccent.opacity(colorScheme == .dark ? 0.16 : 0.11))
                    .frame(width: 84, height: 84)
                    .overlay(Circle().stroke(ringAccent, lineWidth: 1.5))

                voiceRingIcon(isActive: isActive, accent: ringAccent)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive ? "Couper la conversation" : "Parler à Maya")
    }

    @ViewBuilder
    private func voiceRingIcon(isActive: Bool, accent: Color) -> some View {
        if controller.phase == .thinking || controller.phase == .capturingPhoto {
            ProgressView()
                .tint(accent)
                .scaleEffect(1.15)
        } else {
            Image(systemName: isActive ? "stop.fill" : "mic")
                .font(.system(size: isActive ? 24 : 30, weight: .medium))
                .foregroundStyle(accent)
        }
    }

    // MARK: - Bottom Conversations Drawer

    private var bottomConversationsDrawer: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.mayaCardBorder)
                .frame(width: 36, height: 4)
                .padding(.top, 10)
                .padding(.bottom, 10)

            HStack {
                Text("CONVERSATIONS")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
                Spacer()
                if !conversations.isEmpty {
                    Text("\(conversations.count)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 8)

            if conversations.isEmpty {
                emptyConversationsView
            } else {
                conversationsList
            }
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: 266)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 26,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 26
            )
            .fill(Color.mayaCard)
            .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(
                topLeadingRadius: 26,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 26
            )
            .stroke(Color.mayaCardBorder, lineWidth: 0.7)
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private var conversationsList: some View {
        List {
            ForEach(conversations) { conversation in
                NavigationLink {
                    ConversationDetailView(conversation: conversation)
                } label: {
                    ConversationRowView(conversation: conversation)
                }
                .listRowBackground(Color.mayaCardSub)
                .listRowSeparatorTint(Color.mayaCardBorder)
                .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            }
            .onDelete(perform: deleteConversations)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.mayaCardBorder, lineWidth: 0.6)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var emptyConversationsView: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 10)
            Image(systemName: "waveform")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            Text("Aucune conversation")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            Text("Dites « Maya » ou ouvrez Commandes en haut à droite.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer(minLength: 16)
        }
        .frame(maxWidth: .infinity)
        .background(Color.mayaCardSub, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.mayaCardBorder, lineWidth: 0.6)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.orange.opacity(0.35), lineWidth: 0.8)
        )
    }

    // MARK: - Computed Labels & Colors

    private var activeAccentColor: Color {
        switch controller.specialMode {
        case .meetingRecording: return .red
        case .liveTranslation: return .blue
        case .none:
            return controller.phase.isConversationActive ? .red : Color.mayaAccent
        }
    }

    private var statusDotColor: Color {
        switch controller.phase {
        case .idle: return .secondary
        case .standby: return Color.mayaAccent
        case .listeningCommand: return Color.mayaAccent
        case .capturingPhoto: return .orange
        case .thinking: return .indigo
        case .speaking: return Color.mayaAccent
        }
    }

    private var headlineStatus: String {
        switch controller.specialMode {
        case .meetingRecording: return "Enregistrement réunion"
        case .liveTranslation: return "Traduction en direct"
        case .none: break
        }
        if let toolLabel = controller.activeToolLabel, !toolLabel.isEmpty {
            return toolLabel
        }
        switch controller.phase {
        case .idle: return "Veille désactivée"
        case .standby: return "Maya à l'écoute"
        case .listeningCommand: return "Je t'écoute"
        case .capturingPhoto: return "Capture photo"
        case .thinking: return "Réflexion"
        case .speaking: return "Maya répond"
        }
    }

    private var subtitleTranscript: String {
        if !controller.liveTranscript.isEmpty {
            return controller.liveTranscript
        }
        switch controller.phase {
        case .idle:
            return "Activez la veille en haut à gauche ou appuyez sur le micro."
        case .standby:
            return "Appuyez ou dites « Maya »"
        case .listeningCommand:
            return "Terminez par « point » ou marquez une courte pause."
        case .capturingPhoto:
            return "Enregistrement dans la galerie…"
        case .thinking:
            return "Traitement de votre demande…"
        case .speaking:
            return "Lecture vocale en cours…"
        }
    }

    private func deleteConversations(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(conversations[index])
        }
        try? modelContext.save()
    }
}

private struct ConversationRowView: View {
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if conversation.hasPhotos {
                    Image(systemName: "camera")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.mayaAccent)
                }

                Text(conversation.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer()

                Text(conversation.updatedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Text(conversation.previewText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
