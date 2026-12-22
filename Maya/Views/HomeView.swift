import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Conversation.updatedAt, order: .reverse)
    private var conversations: [Conversation]

    @ObservedObject var controller: MayaAssistantController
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
                    Color.mayaAccent.opacity(colorScheme == .dark ? 0.14 : 0.09),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.30),
                startRadius: 10,
                endRadius: 270
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Top Bar (Standby Pill Left + Notes / Commandes / Réglages Right)

    private var topBar: some View {
        HStack(spacing: 10) {
            standbyPillButton

            Spacer()

            HStack(spacing: 9) {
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
            HStack(spacing: 7) {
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
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.mayaCard, in: Capsule())
            .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Désactiver la veille" : "Activer la veille")
    }

    private func topCircleButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(Color.mayaCard, in: Circle())
                .overlay(Circle().stroke(Color.mayaCardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - Center Precision Voice Ring

    private var centerVoiceSection: some View {
        VStack(spacing: 20) {
            voiceRingButton

            VStack(spacing: 6) {
                Text(headlineStatus)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)

                if let speaker = controller.recognizedSpeaker {
                    Label("Voix : \(speaker.displayBadge)", systemImage: "person.wave.2")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.mayaAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.mayaAccent.opacity(0.12), in: Capsule())
                }

                Text(subtitleTranscript)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(minHeight: 38, alignment: .top)
            }
        }
    }

    private var voiceRingButton: some View {
        let isActive = controller.phase.isConversationActive
        let shouldPulse = isActive || controller.phase == .standby
        let ringAccent: Color = isActive ? .red : Color.mayaAccent

        return Button {
            controller.toggleConversationFromTrigger()
        } label: {
            ZStack {
                Circle()
                    .stroke(ringAccent.opacity(shouldPulse ? 0.42 : 0.14), lineWidth: 1)
                    .frame(width: 148, height: 148)
                    .scaleEffect(shouldPulse ? pulseScale : 1.0)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                            pulseScale = 1.06
                        }
                    }

                Circle()
                    .fill(Color.mayaCard)
                    .frame(width: 120, height: 120)
                    .overlay(Circle().stroke(Color.mayaCardBorder, lineWidth: 0.8))

                Circle()
                    .fill(ringAccent.opacity(colorScheme == .dark ? 0.16 : 0.11))
                    .frame(width: 86, height: 86)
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
        .frame(maxHeight: 270)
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
            return "Terminez par « point » ou marquez une pause."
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
