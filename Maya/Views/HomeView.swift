import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Conversation.updatedAt, order: .reverse)
    private var conversations: [Conversation]

    @ObservedObject var controller: MayaAssistantController
    @State private var showingSettings = false
    @State private var showingNotes = false
    @State private var pulseScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            ZStack {
                Color.mayaBackground.ignoresSafeArea()

                VStack(spacing: 14) {
                    hardwareStatusRow
                        .padding(.horizontal, 16)
                        .padding(.top, 4)

                    assistantControlCard
                        .padding(.horizontal, 16)

                    if let error = controller.lastErrorMessage, !error.isEmpty {
                        errorBanner(error)
                            .padding(.horizontal, 16)
                    }

                    historySection
                }
            }
            .navigationTitle("Maya")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("Maya")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Text("Meta Assistante Yeux & Audio")
                            .font(.caption2)
                            .foregroundStyle(Color.mayaCyan.opacity(0.85))
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingNotes = true
                    } label: {
                        Image(systemName: "note.text")
                            .foregroundStyle(Color.mayaCyan)
                    }
                    .accessibilityLabel("Notes Maya")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .foregroundStyle(Color.mayaCyan)
                    }
                    .accessibilityLabel("Réglages")
                }
            }
            .sheet(isPresented: $showingNotes) {
                NotesView()
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(controller: controller)
                    .preferredColorScheme(.dark)
            }
        }
    }

    // MARK: - Hardware & Glasses Status Row

    private var hardwareStatusRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label(
                    controller.audioRoute.summary,
                    systemImage: controller.audioRoute.isBluetooth ? "wave.3.right.circle.fill" : "iphone"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(controller.audioRoute.isBluetooth ? Color.mayaCyan : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.mayaCard, in: Capsule())
                .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 1))

                Button {
                    showingSettings = true
                } label: {
                    Label(
                        controller.glassesState.badgeText,
                        systemImage: controller.glassesState.isConnected ? "eyeglasses" : "eyeglasses"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(controller.glassesState.isConnected ? Color.mayaCyan : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.mayaCard, in: Capsule())
                    .overlay(
                        Capsule().stroke(
                            controller.glassesState.isConnected ? Color.mayaCyan.opacity(0.6) : Color.mayaCardBorder,
                            lineWidth: 1
                        )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Main Assistant Card (Status + Transcript + Mic + Standby Toggle)

    private var assistantControlCard: some View {
        let borderColor: Color = controller.phase.isConversationActive
            ? Color.mayaCyan.opacity(0.75)
            : Color.mayaCardBorder

        return VStack(spacing: 16) {
            phaseHeaderView
            liveTranscriptBox
            controlsRowView
        }
        .padding(16)
        .background(Color.mayaCard, in: RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(borderColor, lineWidth: 1.2)
        )
    }

    private var phaseHeaderView: some View {
        let displayTitle = controller.activeToolLabel ?? controller.phase.statusTitle

        return HStack(spacing: 8) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 10, height: 10)
                .shadow(color: statusDotColor.opacity(0.8), radius: 6)

            Text(displayTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer()

            if controller.phase == .thinking || controller.phase == .capturingPhoto {
                ProgressView()
                    .tint(Color.mayaCyan)
                    .scaleEffect(0.85)
            }
        }
    }

    private var liveTranscriptBox: some View {
        let isEmpty = controller.liveTranscript.isEmpty
        let headerTitle = controller.phase == .speaking ? "Réponse de Maya" : "Transcription en direct"
        let displayText = isEmpty ? placeholderTranscript : controller.liveTranscript

        return VStack(alignment: .leading, spacing: 4) {
            Text(headerTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            ScrollView {
                Text(displayText)
                    .font(.body)
                    .foregroundStyle(isEmpty ? Color.secondary : Color.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 46, maxHeight: 74)
        }
        .padding(12)
        .background(Color.mayaBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.mayaCardBorder.opacity(0.9), lineWidth: 1)
        )
    }

    private var controlsRowView: some View {
        HStack(spacing: 20) {
            standbyToggleButton
            Spacer()
            bigMicButton
            Spacer()
            providerSummaryView
        }
    }

    private var standbyToggleButton: some View {
        let isOn = controller.isStandbyEnabled
        let iconName = isOn ? "ear.badge.waveform" : "ear"
        let title = isOn ? "Veille ON" : "Veille OFF"
        let fgColor: Color = isOn ? Color.mayaBackground : .white
        let bgColor: Color = isOn ? Color.mayaCyan : Color.mayaBackground
        let borderColor: Color = isOn ? Color.mayaCyan : Color.mayaCardBorder

        return Button {
            controller.toggleStandby()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: iconName)
                    .font(.title3)
                Text(title)
                    .font(.caption.weight(.bold))
            }
            .frame(width: 96, height: 64)
            .foregroundStyle(fgColor)
            .background(bgColor, in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(borderColor, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Désactiver la veille" : "Activer la veille")
    }

    private var bigMicButton: some View {
        let isActive = controller.phase.isConversationActive
        let shouldPulse = isActive || controller.phase == .standby
        let gradientColors: [Color] = isActive
            ? [Color.red.opacity(0.95), Color.orange.opacity(0.85)]
            : [Color.mayaCyan, Color(red: 0.0, green: 0.56, blue: 0.78)]
        let iconName = isActive ? "stop.fill" : "mic.fill"
        let iconColor: Color = isActive ? .white : Color.mayaBackground

        return Button {
            controller.toggleConversationFromTrigger()
        } label: {
            ZStack {
                if shouldPulse {
                    Circle()
                        .stroke(micAccentColor.opacity(0.35), lineWidth: 3)
                        .frame(width: 88, height: 88)
                        .scaleEffect(pulseScale)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) {
                                pulseScale = 1.12
                            }
                        }
                        .onDisappear {
                            pulseScale = 1.0
                        }
                }

                Circle()
                    .fill(
                        LinearGradient(
                            colors: gradientColors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 74, height: 74)
                    .shadow(color: micAccentColor.opacity(0.45), radius: 14, y: 4)

                Image(systemName: iconName)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(iconColor)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive ? "Couper la conversation" : "Démarrer une conversation")
    }

    private var providerSummaryView: some View {
        let cameraLabel = controller.settings.photoSource == .metaGlasses ? "Cam. Lunettes" : "Cam. iPhone"

        return VStack(alignment: .trailing, spacing: 4) {
            Text("Vertex AI")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.mayaCyan)
            Text(cameraLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(width: 96, alignment: .trailing)
    }

    // MARK: - Conversation History List

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Historique")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if !conversations.isEmpty {
                    Text("\(conversations.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.mayaCyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.mayaCard, in: Capsule())
                }
            }
            .padding(.horizontal, 16)

            if conversations.isEmpty {
                emptyHistoryView
            } else {
                List {
                    ForEach(conversations) { conversation in
                        NavigationLink {
                            ConversationDetailView(conversation: conversation)
                        } label: {
                            ConversationRowView(conversation: conversation)
                        }
                        .listRowBackground(Color.mayaCard)
                        .listRowSeparatorTint(Color.mayaCardBorder)
                    }
                    .onDelete(perform: deleteConversations)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var emptyHistoryView: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.and.mic")
                .font(.system(size: 36))
                .foregroundStyle(Color.mayaCyan.opacity(0.7))

            Text("Aucune conversation")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 6) {
                Text("Exemples à voix haute :")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.mayaCyan)
                Text("• « Maya, quel temps fait-il ici ? »")
                Text("• « Maya, combien de pas j'ai fait sur Fitbit ? »")
                Text("• « Maya, ajoute un RDV demain à 14 h »")
                Text("• « Maya, mets un minuteur de 10 minutes »")
                Text("• « Maya, qu'est-ce qu'il y a devant moi ? »")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(14)
            .background(Color.mayaCard, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.mayaCardBorder, lineWidth: 1))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.orange.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Helpers

    private var statusDotColor: Color {
        switch controller.phase {
        case .idle: return .gray
        case .standby: return Color.mayaCyan
        case .listeningCommand: return .green
        case .capturingPhoto: return .yellow
        case .thinking: return .purple
        case .speaking: return Color.mayaCyan
        }
    }

    private var micAccentColor: Color {
        controller.phase.isConversationActive ? .red : Color.mayaCyan
    }

    private var placeholderTranscript: String {
        switch controller.phase {
        case .idle:
            return "Activez la veille ou appuyez sur le micro (ou sur la branche des lunettes)."
        case .standby:
            return "En attente du mot « Maya »…"
        case .listeningCommand:
            return "Parlez maintenant (fin après 1,8 s de silence)…"
        case .capturingPhoto:
            return "Récupération de l'image…"
        case .thinking:
            return "Envoi de votre demande à l'IA…"
        case .speaking:
            return "Lecture de la réponse…"
        }
    }

    private func deleteConversations(at offsets: IndexSet) {
        for index in offsets {
            let item = conversations[index]
            modelContext.delete(item)
        }
        try? modelContext.save()
    }
}

private struct ConversationRowView: View {
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(conversation.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                if conversation.hasPhotos {
                    Image(systemName: "photo.fill")
                        .font(.caption2)
                        .foregroundStyle(Color.mayaCyan)
                }

                Spacer()

                Text(conversation.updatedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text(conversation.previewText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer()

                Text("\(conversation.messages.count) msg")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.mayaCyan.opacity(0.85))
            }
        }
        .padding(.vertical, 4)
    }
}
