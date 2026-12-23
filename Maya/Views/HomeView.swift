import SwiftData
import SwiftUI

private enum ConversationsDrawerDetent: Int {
    case collapsed = 0
    case medium = 1
    case expanded = 2

    var nextOnTap: ConversationsDrawerDetent {
        switch self {
        case .collapsed: return .medium
        case .medium: return .expanded
        case .expanded: return .collapsed
        }
    }
}

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Conversation.updatedAt, order: .reverse)
    private var conversations: [Conversation]

    @ObservedObject var controller: MayaAssistantController
    @ObservedObject var settings: AppSettings

    @State private var showingMeals = false
    @State private var showingNotes = false
    @State private var showingCommands = false
    @State private var showingSettings = false
    @State private var showingVoiceProfiles = false
    @State private var pulseScale: CGFloat = 1.0

    @State private var drawerDetent: ConversationsDrawerDetent = .collapsed
    @State private var dragOffsetY: CGFloat = 0
    @State private var searchQuery: String = ""
    @State private var keyboardInput: String = ""
    @FocusState private var isKeyboardFocused: Bool

    init(controller: MayaAssistantController) {
        self.controller = controller
        self.settings = controller.settings
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    obsidianBackground

                    VStack(spacing: 0) {
                        topBar
                            .padding(.horizontal, 18)
                            .padding(.top, 8)

                        permanentStatusStrip
                            .padding(.horizontal, 18)
                            .padding(.top, 10)

                        if let error = controller.lastErrorMessage, !error.isEmpty {
                            errorBanner(error)
                                .padding(.horizontal, 18)
                                .padding(.top, 8)
                        }

                        Spacer(minLength: 10)

                        centerVoiceSection
                            .padding(.horizontal, 22)

                        specialModesQuickBar
                            .padding(.horizontal, 18)
                            .padding(.top, 12)

                        Spacer(minLength: 10)

                        permanentKeyboardBar
                            .padding(.horizontal, 16)
                            .padding(.bottom, drawerDetent == .collapsed ? 66 : 12)
                    }
                    .opacity(drawerDetent == .expanded ? 0.18 : 1.0)
                    .allowsHitTesting(drawerDetent != .expanded)

                    if drawerDetent == .expanded {
                        Color.black.opacity(0.35)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                    drawerDetent = .collapsed
                                }
                            }
                    }

                    collapsibleConversationsDrawer(totalHeight: geo.size.height)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingMeals) {
                MealsAndHealthView(controller: controller)
                    .preferredColorScheme(settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingNotes) {
                NotesView()
                    .preferredColorScheme(settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingCommands) {
                CommandsGuideView()
                    .preferredColorScheme(settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(controller: controller)
                    .preferredColorScheme(settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingVoiceProfiles) {
                VoiceProfilesView(controller: controller)
                    .preferredColorScheme(settings.themeMode.colorScheme)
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

    // MARK: - Permanent Speaker, Color-Coded Mode & FR/EN Strip

    private var permanentStatusStrip: some View {
        HStack(spacing: 8) {
            speakerBadgeButton
            personalityModeMenuPill
            Spacer(minLength: 0)
            languageTogglePill
        }
    }

    private var speakerBadgeButton: some View {
        let speaker = controller.recognizedSpeaker
        let speakerLabel = speaker?.name ?? "Inconnu"
        let isIdentified = speaker != nil

        return Button {
            showingVoiceProfiles = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isIdentified ? "person.wave.2.fill" : "person.wave.2")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isIdentified ? Color.mayaAccent : .secondary)

                Text(speakerLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isIdentified ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isIdentified ? Color.mayaAccent.opacity(0.14) : Color.mayaCard,
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    isIdentified ? Color.mayaAccent.opacity(0.45) : Color.mayaCardBorder,
                    lineWidth: 0.8
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Interlocuteur détecté : \(speakerLabel)")
    }

    private var personalityModeMenuPill: some View {
        let mode = settings.personalityMode
        let color = mode.badgeColor

        return Menu {
            ForEach(AssistantPersonalityMode.allCases) { option in
                Button {
                    controller.setPersonalityMode(option)
                } label: {
                    Label {
                        Text(option.displayName)
                    } icon: {
                        Image(systemName: option == mode ? "checkmark" : option.systemImage)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)

                Image(systemName: mode.systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)

                Text(mode.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(color.opacity(0.8))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color.opacity(0.15), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.45), lineWidth: 0.9))
        }
        .accessibilityLabel("Changer le mode de parole, actuellement \(mode.displayName)")
    }

    private var languageTogglePill: some View {
        let current = controller.detectedSpokenLanguage == .english ? SupportedSpokenLanguage.english : .french
        let nextLang: SupportedSpokenLanguage = current == .french ? .english : .french

        return Button {
            controller.switchCommandLanguage(nextLang)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "globe")
                    .font(.caption2.weight(.semibold))
                Text(current.shortCode)
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.mayaCard, in: Capsule())
            .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Langue détectée : \(current.displayName). Appuyer pour basculer vers \(nextLang.displayName).")
    }

    // MARK: - Center Precision Voice Ring

    private var centerVoiceSection: some View {
        VStack(spacing: 16) {
            voiceRingButton

            VStack(spacing: 6) {
                Text(headlineStatus)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)

                if controller.isOfflineFallbackActive {
                    Label("Hors-ligne", systemImage: "wifi.slash")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }

                Text(subtitleTranscript)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .frame(minHeight: 40, alignment: .top)
            }
        }
    }

    // MARK: - 1-Tap Meeting & Translation Special Mode Controls

    @ViewBuilder
    private var specialModesQuickBar: some View {
        switch controller.specialMode {
        case .meetingRecording(let startedAt):
            Button {
                controller.stopSpecialModeFromUI()
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color.red).frame(width: 7, height: 7)
                    Text("Réunion · ")
                    Text(startedAt, style: .timer)
                        .monospacedDigit()
                    Text("· Terminer et résumer")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.15), in: Capsule())
                .overlay(Capsule().stroke(Color.red.opacity(0.4), lineWidth: 0.9))
            }
            .buttonStyle(.plain)

        case .liveTranslation(let source, let target, let detected):
            HStack(spacing: 8) {
                Menu {
                    Button("Auto (EN ↔ FR)") {
                        controller.updateLiveTranslationLanguages(source: .auto, target: .french)
                    }
                    Button("Anglais → Français") {
                        controller.updateLiveTranslationLanguages(source: .english, target: .french)
                    }
                    Button("Français → Anglais") {
                        controller.updateLiveTranslationLanguages(source: .french, target: .english)
                    }
                    Button("Espagnol → Français") {
                        controller.updateLiveTranslationLanguages(source: .spanish, target: .french)
                    }
                    Button("Allemand → Français") {
                        controller.updateLiveTranslationLanguages(source: .german, target: .french)
                    }
                    Button("Italien → Français") {
                        controller.updateLiveTranslationLanguages(source: .italian, target: .french)
                    }
                } label: {
                    let srcLabel = detected?.shortCode ?? source.shortCode
                    HStack(spacing: 5) {
                        Image(systemName: "waveform.and.magnifyingglass")
                            .font(.caption2.weight(.semibold))
                        Text("\(srcLabel) → \(target.shortCode)")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.blue.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(Color.blue.opacity(0.35), lineWidth: 0.8))
                }

                Button {
                    controller.stopSpecialModeFromUI()
                } label: {
                    Label("Quitter", systemImage: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color.mayaCard, in: Capsule())
                        .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }

        case .none:
            HStack(spacing: 10) {
                Button {
                    controller.startMeetingRecordingFromUI()
                } label: {
                    Label("Réunion", systemImage: "record.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.mayaCard, in: Capsule())
                        .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)

                Button {
                    controller.startLiveTranslationFromUI(source: .auto, target: .french)
                } label: {
                    Label("Traducteur EN ↔ FR", systemImage: "character.book.closed")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.mayaCard, in: Capsule())
                        .overlay(Capsule().stroke(Color.mayaCardBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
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
                    .frame(width: 136, height: 136)
                    .scaleEffect(shouldPulse ? pulseScale : 1.0)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                            pulseScale = 1.06
                        }
                    }

                Circle()
                    .fill(Color.mayaCard)
                    .frame(width: 110, height: 110)
                    .overlay(Circle().stroke(Color.mayaCardBorder, lineWidth: 0.8))

                Circle()
                    .fill(ringAccent.opacity(colorScheme == .dark ? 0.16 : 0.11))
                    .frame(width: 78, height: 78)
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
                .scaleEffect(1.1)
        } else {
            Image(systemName: isActive ? "stop.fill" : "mic")
                .font(.system(size: isActive ? 22 : 28, weight: .medium))
                .foregroundStyle(accent)
        }
    }

    // MARK: - Always-Available Keyboard Input Bar (Library / Silent Mode)

    private var permanentKeyboardBar: some View {
        HStack(spacing: 8) {
            Button {
                settings.keyboardSilentReplies.toggle()
            } label: {
                Image(systemName: settings.keyboardSilentReplies ? "speaker.slash" : "speaker.wave.2")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(settings.keyboardSilentReplies ? .secondary : Color.mayaAccent)
                    .frame(width: 30, height: 30)
                    .background(Color.mayaCardSub, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(settings.keyboardSilentReplies ? "Réponse silencieuse activée" : "Réponse vocale activée")

            TextField("Écrire à Maya…", text: $keyboardInput)
                .font(.subheadline)
                .textInputAutocapitalization(.sentences)
                .submitLabel(.send)
                .focused($isKeyboardFocused)
                .onSubmit {
                    sendTypedPrompt()
                }

            Button {
                sendTypedPrompt()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(
                        keyboardInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? Color.secondary.opacity(0.45)
                            : Color.mayaAccent
                    )
            }
            .buttonStyle(.plain)
            .disabled(keyboardInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Envoyer le message à Maya")
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(Color.mayaCard, in: RoundedRectangle(cornerRadius: 22))
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.mayaCardBorder, lineWidth: 0.9)
        )
    }

    private func sendTypedPrompt() {
        let text = keyboardInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        keyboardInput = ""
        isKeyboardFocused = false
        controller.submitKeyboardPrompt(text, silent: settings.keyboardSilentReplies)
    }

    // MARK: - 3-Detent Collapsible & Full-Screen Conversations Drawer

    private func drawerHeight(for detent: ConversationsDrawerDetent, totalHeight: CGFloat) -> CGFloat {
        switch detent {
        case .collapsed:
            return 54
        case .medium:
            return max(260, totalHeight * 0.46)
        case .expanded:
            return max(440, totalHeight * 0.88)
        }
    }

    private var filteredConversations: [Conversation] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return conversations }
        return conversations.filter { conv in
            conv.title.localizedCaseInsensitiveContains(q) ||
            conv.previewText.localizedCaseInsensitiveContains(q)
        }
    }

    private func collapsibleConversationsDrawer(totalHeight: CGFloat) -> some View {
        let baseHeight = drawerHeight(for: drawerDetent, totalHeight: totalHeight)
        let minHeight: CGFloat = 54
        let maxHeight = max(440, totalHeight * 0.88)
        let liveHeight = min(maxHeight, max(minHeight, baseHeight - dragOffsetY))

        return VStack(spacing: 0) {
            // Drag Handle & Header Bar
            VStack(spacing: 6) {
                Capsule()
                    .fill(Color.mayaCardBorder)
                    .frame(width: 40, height: 4)
                    .padding(.top, 9)

                HStack(spacing: 8) {
                    Text("CONVERSATIONS")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.7)

                    if !conversations.isEmpty {
                        Text("\(conversations.count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.mayaAccent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.mayaAccent.opacity(0.14), in: Capsule())
                            .monospacedDigit()
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Text(drawerDetent == .expanded ? "Réduire" : (drawerDetent == .collapsed ? "Ouvrir" : "Plein écran"))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: drawerDetent == .expanded ? "chevron.down" : "chevron.up")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                isKeyboardFocused = false
                withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                    drawerDetent = drawerDetent.nextOnTap
                }
            }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        dragOffsetY = value.translation.height
                    }
                    .onEnded { value in
                        let predicted = value.predictedEndTranslation.height
                        let next: ConversationsDrawerDetent
                        if predicted < -70 {
                            next = drawerDetent == .collapsed ? .medium : .expanded
                        } else if predicted > 70 {
                            next = drawerDetent == .expanded ? .medium : .collapsed
                        } else {
                            let finalH = baseHeight - value.translation.height
                            let medH = drawerHeight(for: .medium, totalHeight: totalHeight)
                            let expH = drawerHeight(for: .expanded, totalHeight: totalHeight)
                            if finalH < (minHeight + medH) / 2 {
                                next = .collapsed
                            } else if finalH < (medH + expH) / 2 {
                                next = .medium
                            } else {
                                next = .expanded
                            }
                        }
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                            dragOffsetY = 0
                            drawerDetent = next
                        }
                    }
            )

            if drawerDetent != .collapsed {
                if conversations.count >= 4 || !searchQuery.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Rechercher une discussion…", text: $searchQuery)
                            .font(.subheadline)
                            .autocorrectionDisabled()
                        if !searchQuery.isEmpty {
                            Button {
                                searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.mayaCardSub, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.mayaCardBorder, lineWidth: 0.7))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }

                if filteredConversations.isEmpty {
                    emptyConversationsView
                } else {
                    conversationsSpacedCardsList
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: liveHeight, alignment: .top)
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 24,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 24
            )
            .fill(Color.mayaCard)
            .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(
                topLeadingRadius: 24,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 24
            )
            .stroke(Color.mayaCardBorder, lineWidth: 0.8)
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private var conversationsSpacedCardsList: some View {
        List {
            ForEach(filteredConversations) { conversation in
                NavigationLink {
                    ConversationDetailView(conversation: conversation)
                } label: {
                    ConversationRowView(conversation: conversation)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.mayaCardSub)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.mayaCardBorder, lineWidth: 0.9)
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
            .onDelete(perform: deleteFilteredConversations)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .padding(.bottom, 6)
    }

    private var emptyConversationsView: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 10)
            Image(systemName: "waveform")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            Text(searchQuery.isEmpty ? "Aucune conversation" : "Aucun résultat")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            Text(searchQuery.isEmpty ? "Dites « Maya » ou écrivez ci-dessus." : "Essaie un autre mot-clé.")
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
                .stroke(Color.mayaCardBorder, lineWidth: 0.7)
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
        .padding(.vertical, 9)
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
            return controller.phase.isConversationActive ? .red : settings.personalityMode.badgeColor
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
            return "Activez la veille en haut à gauche, appuyez sur le micro ou écrivez ci-dessous."
        case .standby:
            return "Dites « Maya » ou écrivez ci-dessous"
        case .listeningCommand:
            return "Terminez par « point » ou marquez une courte pause."
        case .capturingPhoto:
            return "Enregistrement dans la galerie…"
        case .thinking:
            return "Traitement de votre demande…"
        case .speaking:
            return "Dites « Stop » pour interrompre."
        }
    }

    private func deleteFilteredConversations(at offsets: IndexSet) {
        let targets = offsets.map { filteredConversations[$0] }
        for conv in targets {
            modelContext.delete(conv)
        }
        try? modelContext.save()
    }
}

private struct ConversationRowView: View {
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if conversation.hasPhotos {
                    Image(systemName: "camera")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.mayaAccent)
                }

                Text(conversation.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(conversation.updatedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(alignment: .bottom, spacing: 8) {
                Text(conversation.previewText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer(minLength: 4)

                Text("\(conversation.messages.count) msg")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.mayaCard, in: Capsule())
                    .monospacedDigit()
            }
        }
    }
}
