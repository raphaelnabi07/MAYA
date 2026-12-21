import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var controller: MayaAssistantController
    @ObservedObject var settings: AppSettings

    @State private var geminiKeyInput: String = ""
    @State private var vertexKeyInput: String = ""
    @State private var claudeKeyInput: String = ""
    @State private var elevenLabsKeyInput: String = ""
    @State private var savedBanner: String?

    @State private var appleVoices: [AppleVoiceOption] = []
    @State private var elevenLabsVoices: [ElevenLabsVoice] = []
    @State private var isLoadingElevenVoices = false
    @State private var elevenVoicesError: String?
    @State private var glassesError: String?

    init(controller: MayaAssistantController) {
        self.controller = controller
        self.settings = controller.settings
    }

    var body: some View {
        NavigationStack {
            Form {
                profileSection
                aiProviderSection
                apiKeysSection
                photoAndGlassesSection
                voiceSection
                siriSection
            }
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") {
                        dismiss()
                    }
                    .foregroundStyle(Color.mayaCyan)
                }
            }
            .onAppear {
                loadInitialState()
            }
        }
    }

    // MARK: - Sections

    private var profileSection: some View {
        Section {
            TextField("Ton prénom (ex. Raphaël)", text: $settings.userFirstName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
        } header: {
            Text("Profil")
        } footer: {
            Text("Accueil vocal sans demande immédiate : « \(settings.greetingPrompt) »")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var aiProviderSection: some View {
        Section {
            Picker("Fournisseur IA", selection: $settings.aiProvider) {
                ForEach(AIProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }

            switch settings.aiProvider {
            case .gemini:
                Picker("Modèle Gemini rapide", selection: $settings.geminiModel) {
                    ForEach(GeminiModelPreset.presets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                    if !GeminiModelPreset.presets.contains(where: { $0.id == settings.geminiModel }) {
                        Text("Personnalisé : \(settings.geminiModel)").tag(settings.geminiModel)
                    }
                }

                TextField("Nom exact du modèle Gemini", text: $settings.geminiModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())

                Toggle("Repli auto sur quota atteint (429)", isOn: $settings.geminiFallbackEnabled)
                    .tint(Color.mayaCyan)

                if settings.geminiFallbackEnabled {
                    TextField("Modèle de secours (ex. gemini-2.5-flash-lite)", text: $settings.geminiFallbackModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                }

            case .vertexAI:
                Picker("Modèle Vertex AI", selection: $settings.vertexModel) {
                    ForEach(VertexModelPreset.presets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                    if !VertexModelPreset.presets.contains(where: { $0.id == settings.vertexModel }) {
                        Text("Personnalisé : \(settings.vertexModel)").tag(settings.vertexModel)
                    }
                }

                TextField("Nom exact du modèle Vertex AI", text: $settings.vertexModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())

                Toggle("Repli auto sur quota atteint (429)", isOn: $settings.vertexFallbackEnabled)
                    .tint(Color.mayaCyan)

                if settings.vertexFallbackEnabled {
                    TextField("Modèle de secours (ex. gemini-2.5-flash)", text: $settings.vertexFallbackModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                }

            case .claude:
                Picker("Modèle Claude", selection: $settings.claudeModel) {
                    ForEach(ClaudeModelPreset.presets) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                    if !ClaudeModelPreset.presets.contains(where: { $0.id == settings.claudeModel }) {
                        Text("Personnalisé : \(settings.claudeModel)").tag(settings.claudeModel)
                    }
                }

                TextField("Nom exact du modèle Claude", text: $settings.claudeModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
            }
        } header: {
            Text("Intelligence Artificielle")
        } footer: {
            switch settings.aiProvider {
            case .gemini:
                Text("Clé Google AI Studio (Free Tier gratuit ou portefeuille prépayé Tier 1).")
            case .vertexAI:
                Text("Utilise directement tes crédits Google Cloud (dont les 9,11 €/mois Google AI Pro + crédit de bienvenue) sans dépôt prépayé, via une clé API Vertex AI.")
            case .claude:
                Text("L'API Anthropic nécessite un compte console.anthropic.com avec crédit actif.")
            }
        }
        .listRowBackground(Color.mayaCard)
    }

    private var apiKeysSection: some View {
        Section {
            keyRow(
                title: "Clé API Gemini (Google AI Studio)",
                placeholder: "AIza…",
                text: $geminiKeyInput,
                keychainKey: .geminiAPIKey
            )

            keyRow(
                title: "Clé API Vertex AI (Google Cloud)",
                placeholder: "AQ.… ou AIza…",
                text: $vertexKeyInput,
                keychainKey: .vertexAPIKey
            )

            keyRow(
                title: "Clé API Claude (Anthropic)",
                placeholder: "sk-ant-…",
                text: $claudeKeyInput,
                keychainKey: .claudeAPIKey
            )

            keyRow(
                title: "Clé API ElevenLabs (optionnelle)",
                placeholder: "sk_…",
                text: $elevenLabsKeyInput,
                keychainKey: .elevenLabsAPIKey
            )

            if let savedBanner {
                Label(savedBanner, systemImage: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(Color.mayaCyan)
            }
        } header: {
            Text("Clés API (Keychain chiffré)")
        } footer: {
            Text("Les clés sont stockées uniquement dans le Keychain de ton iPhone et jamais dans le code source.")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var photoAndGlassesSection: some View {
        Section {
            Picker("Source photo « devant moi »", selection: $settings.photoSource) {
                ForEach(PhotoSource.allCases) { source in
                    Text(source.displayName).tag(source)
                }
            }

            HStack {
                Text("État des lunettes")
                Spacer()
                Text(controller.glassesState.badgeText)
                    .font(.caption)
                    .foregroundStyle(controller.glassesState.isConnected ? Color.mayaCyan : .secondary)
                    .multilineTextAlignment(.trailing)
            }

            if controller.metaGlasses.isSDKAvailable {
                Button {
                    Task {
                        glassesError = nil
                        do {
                            try await controller.metaGlasses.startRegistration()
                        } catch {
                            glassesError = error.localizedDescription
                        }
                    }
                } label: {
                    Label("Associer les lunettes Ray-Ban Meta", systemImage: "eyeglasses")
                        .foregroundStyle(Color.mayaCyan)
                }
            } else {
                Text("Audio Bluetooth + tap sur la branche fonctionnent directement. Pour prendre des photos via la caméra des lunettes, compile la variante project-glasses.yml (SDK Meta).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let glassesError {
                Text(glassesError)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Photo & Lunettes Ray-Ban Meta")
        } footer: {
            Text("La commande « la dernière photo de ma galerie » lit toujours ta photothèque iOS (redimensionnée en 1280 px JPEG).")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var voiceSection: some View {
        Section {
            Picker("Moteur vocal", selection: $settings.ttsEngine) {
                ForEach(TTSEngine.allCases) { engine in
                    Text(engine.displayName).tag(engine)
                }
            }

            Picker("Voix Apple française", selection: $settings.appleVoiceIdentifier) {
                Text("Automatique (meilleure qualité)").tag("")
                ForEach(appleVoices) { voice in
                    Text(voice.displayLabel).tag(voice.id)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Vitesse de parole Apple")
                    Spacer()
                    Text(String(format: "%.2f", settings.speechRate))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $settings.speechRate, in: 0.40...0.62, step: 0.01)
                    .tint(Color.mayaCyan)
            }

            if settings.ttsEngine == .elevenLabs {
                Button {
                    Task { await fetchElevenVoices() }
                } label: {
                    HStack {
                        Label("Charger les voix ElevenLabs", systemImage: "arrow.clockwise")
                        Spacer()
                        if isLoadingElevenVoices {
                            ProgressView().tint(Color.mayaCyan)
                        }
                    }
                }
                .foregroundStyle(Color.mayaCyan)

                if !elevenLabsVoices.isEmpty {
                    Picker("Voix ElevenLabs", selection: $settings.elevenLabsVoiceID) {
                        Text("Sélectionner une voix").tag("")
                        ForEach(elevenLabsVoices) { voice in
                            Text(voice.name).tag(voice.voiceID)
                        }
                    }
                    .onChange(of: settings.elevenLabsVoiceID) { _, newID in
                        if let match = elevenLabsVoices.first(where: { $0.voiceID == newID }) {
                            settings.elevenLabsVoiceName = match.name
                        }
                    }
                } else if !settings.elevenLabsVoiceName.isEmpty {
                    HStack {
                        Text("Voix sélectionnée")
                        Spacer()
                        Text(settings.elevenLabsVoiceName)
                            .foregroundStyle(.secondary)
                    }
                }

                if let elevenVoicesError {
                    Text(elevenVoicesError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Button {
                controller.testCurrentVoice()
            } label: {
                HStack {
                    Spacer()
                    Label("Tester la voix", systemImage: "speaker.wave.2.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .padding(.vertical, 6)
            }
            .foregroundStyle(Color.mayaBackground)
            .listRowBackground(Color.mayaCyan)
        } header: {
            Text("Voix")
        } footer: {
            Text("Les voix Apple françaises sont triées par qualité (Premium > Améliorée > Standard). Si ElevenLabs échoue ou n'a plus de crédit, Maya bascule automatiquement sur ta voix Apple.")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var siriSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("« Dis Siri, active Maya »", systemImage: "mic.circle.fill")
                    .foregroundStyle(Color.mayaCyan)
                Text("Ouvre l'application et démarre la veille.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider().padding(.vertical, 4)

                Label("« Dis Siri, désactive Maya »", systemImage: "mic.slash.circle.fill")
                    .foregroundStyle(.orange)
                Text("Coupe le micro, la veille et la session audio sans ouvrir l'application.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Raccourcis Siri")
        }
        .listRowBackground(Color.mayaCard)
    }

    // MARK: - Keychain Row Helper

    private func keyRow(
        title: String,
        placeholder: String,
        text: Binding<String>,
        keychainKey: KeychainKey
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if controller.keychain.load(keychainKey) != nil {
                    Text("Enregistrée")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.mayaCyan)
                }
            }
            HStack {
                SecureField(placeholder, text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())

                Button("Enregistrer") {
                    saveKey(text.wrappedValue, for: keychainKey, label: title)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.mayaCyan)
                .foregroundStyle(Color.mayaBackground)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Actions

    private func loadInitialState() {
        geminiKeyInput = controller.keychain.load(.geminiAPIKey) ?? ""
        vertexKeyInput = controller.keychain.load(.vertexAPIKey) ?? ""
        claudeKeyInput = controller.keychain.load(.claudeAPIKey) ?? ""
        elevenLabsKeyInput = controller.keychain.load(.elevenLabsAPIKey) ?? ""
        appleVoices = SpeechSynthesisService.availableFrenchAppleVoices()
    }

    private func saveKey(_ value: String, for key: KeychainKey, label: String) {
        do {
            try controller.keychain.save(value, for: key)
            savedBanner = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "\(label) supprimée du Keychain."
                : "\(label) enregistrée dans le Keychain."
        } catch {
            savedBanner = error.localizedDescription
        }
    }

    private func fetchElevenVoices() async {
        let key = elevenLabsKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            elevenVoicesError = "Saisis et enregistre d'abord ta clé API ElevenLabs."
            return
        }
        isLoadingElevenVoices = true
        elevenVoicesError = nil
        do {
            try controller.keychain.save(key, for: .elevenLabsAPIKey)
            let voices = try await controller.speechSynthesis.fetchElevenLabsVoices(apiKey: key)
            elevenLabsVoices = voices
            if voices.isEmpty {
                elevenVoicesError = "Aucune voix renvoyée par ElevenLabs."
            }
        } catch {
            elevenVoicesError = error.localizedDescription
        }
        isLoadingElevenVoices = false
    }
}
