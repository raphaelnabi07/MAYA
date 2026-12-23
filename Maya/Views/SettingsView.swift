import SwiftData
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var voiceProfiles: [VoiceProfile]
    @Query private var savedPlaces: [SavedPlace]
    @ObservedObject var controller: MayaAssistantController
    @ObservedObject var settings: AppSettings
    @ObservedObject private var usageTracker = UsageTracker.shared

    @State private var vertexKeyInput: String = ""
    @State private var elevenLabsKeyInput: String = ""
    @State private var kokoroKeyInput: String = ""
    @State private var fitbitSecretInput: String = ""
    @State private var savedBanner: String?
    @State private var vertexTestResult: String?
    @State private var isTestingVertex = false

    @State private var appleVoices: [AppleVoiceOption] = []
    @State private var elevenLabsVoices: [ElevenLabsVoice] = []
    @State private var isLoadingElevenVoices = false
    @State private var elevenVoicesError: String?
    @State private var kokoroVoices: [String] = []
    @State private var isLoadingKokoroVoices = false
    @State private var kokoroVoicesStatus: String?
    @State private var glassesError: String?
    @State private var fitbitStatusMessage: String?
    @State private var isConnectingFitbit = false
    @State private var isFitbitConnected = false
    @State private var showingVoiceProfiles = false
    @State private var showingSavedPlaces = false

    init(controller: MayaAssistantController) {
        self.controller = controller
        self.settings = controller.settings
    }

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                personalityAndSpeedSection
                profileSection
                aiModelSection
                usageCostSection
                apiKeysSection
                capabilitiesAndFitbitSection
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
                    .foregroundStyle(Color.mayaAccent)
                }
            }
            .onAppear {
                loadInitialState()
            }
            .sheet(isPresented: $showingVoiceProfiles) {
                VoiceProfilesView(controller: controller)
                    .preferredColorScheme(settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showingSavedPlaces) {
                SavedPlacesView(controller: controller)
                    .preferredColorScheme(settings.themeMode.colorScheme)
            }
        }
    }

    // MARK: - Sections

    private var appearanceSection: some View {
        Section {
            Picker("Thème", selection: $settings.themeMode) {
                ForEach(AppThemeMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Apparence")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var personalityAndSpeedSection: some View {
        Section {
            Picker("Mode de Maya", selection: $settings.personalityMode) {
                ForEach(AssistantPersonalityMode.allCases) { mode in
                    Label(mode.displayName, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.menu)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Délai fin de phrase")
                    Spacer()
                    Text(String(format: "%.2f s", settings.endOfUtteranceSilence))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.mayaAccent)
                }
                Slider(value: $settings.endOfUtteranceSilence, in: 0.80...2.00, step: 0.05)
                    .tint(Color.mayaAccent)
            }

            Toggle("Streaming vocal rapide", isOn: $settings.streamingVoiceEnabled)
                .tint(Color.mayaAccent)

            Toggle("Interrompre par « Stop »", isOn: $settings.bargeInEnabled)
                .tint(Color.mayaAccent)

            Toggle("Réponses silencieuses au clavier", isOn: $settings.keyboardSilentReplies)
                .tint(Color.mayaAccent)
        } header: {
            Text("Comportement & Réactivité")
        } footer: {
            Text("\(settings.personalityMode.shortDescription). Quand l'interruption est active, dis simplement « Stop » pendant que Maya parle (iPhone, AirPods ou lunettes) pour la couper immédiatement.")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var usageCostSection: some View {
        let snap = usageTracker.snapshot()
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Crédits mensuels estimés")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(snap.formattedCostSummary)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.mayaAccent)
                }

                ProgressView(value: snap.budgetProgress)
                    .tint(Color.mayaAccent)

                HStack {
                    Text("Aujourd'hui : \(snap.todayRequests) req.")
                    Spacer()
                    Text("Mois : \(snap.monthRequests) req.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(.vertical, 2)

            Button("Réinitialiser le compteur", role: .destructive) {
                usageTracker.reset()
            }
            .font(.caption)
        } header: {
            Text("Consommation Google Cloud (estimation)")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var profileSection: some View {
        Section {
            TextField("Ton prénom (ex. Raphaël)", text: $settings.userFirstName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()

            Button {
                showingVoiceProfiles = true
            } label: {
                HStack {
                    Label("Voix connues (reconnaissance)", systemImage: "person.wave.2")
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(voiceProfiles.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }

            Button {
                showingSavedPlaces = true
            } label: {
                HStack {
                    Label("Lieux favoris (rappels GPS)", systemImage: "mappin.and.ellipse")
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(savedPlaces.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        } header: {
            Text("Profil & Reconnaissance vocale")
        } footer: {
            Text("Accueil vocal sans demande immédiate : « \(settings.greetingPrompt) ». Enregistre ta voix et celles de tes proches pour que Maya sache qui lui parle.")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var aiModelSection: some View {
        Section {
            Picker("Modèle Gemini (Vertex AI)", selection: $settings.vertexModel) {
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
                TextField("Modèle de secours (ex. gemini-3.5-flash)", text: $settings.vertexFallbackModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())
            }
        } header: {
            Text("Intelligence Artificielle — Vertex AI")
        } footer: {
            Text("Utilise directement tes crédits Google Cloud (dont les 9,11 €/mois Google AI Pro) via l'API Gemini sur Vertex AI.")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var apiKeysSection: some View {
        Section {
            vertexCredentialRow

            keyRow(
                title: "Clé API ElevenLabs (voix, optionnelle)",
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
            Text("Pour Vertex AI, colle de préférence le contenu complet du fichier JSON d'un Compte de Service Google Cloud (avec le rôle Vertex AI User) via le bouton « Coller JSON » — zéro erreur 403 et zéro prépayé.")
        }
        .listRowBackground(Color.mayaCard)
    }

    private var vertexCredentialRow: some View {
        let stored = controller.keychain.load(.vertexAPIKey)
        let serviceAccount = stored.flatMap { GoogleServiceAccountCredentials.parse(from: $0) }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Vertex AI (JSON Compte de Service ou Clé API)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if serviceAccount != nil {
                    Text("JSON OAuth2")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.mayaCyan)
                } else if stored != nil {
                    Text("Clé API")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.mayaCyan)
                }
            }

            if let sa = serviceAccount {
                Text("Projet : \(sa.projectID) · \(sa.clientEmail)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color.mayaCyan.opacity(0.9))
                    .lineLimit(2)
            }

            HStack {
                SecureField("Clé API ou coller JSON…", text: $vertexKeyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())

                Button("Enregistrer") {
                    saveKey(vertexKeyInput, for: .vertexAPIKey, label: "Identifiant Vertex AI")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.mayaAccent)
                .foregroundStyle(.white)
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                Button {
                    pasteVertexFromClipboard()
                } label: {
                    Label("Coller JSON", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.bordered)
                .tint(Color.mayaCyan)
                .controlSize(.small)

                Button {
                    Task { await testVertexConnection() }
                } label: {
                    HStack(spacing: 5) {
                        if isTestingVertex {
                            ProgressView().controlSize(.mini).tint(Color.mayaCyan)
                        }
                        Text(isTestingVertex ? "Test…" : "Tester la connexion")
                    }
                }
                .buttonStyle(.bordered)
                .tint(Color.mayaCyan)
                .controlSize(.small)
                .disabled(isTestingVertex)
            }

            if let vertexTestResult {
                Text(vertexTestResult)
                    .font(.caption)
                    .foregroundStyle(vertexTestResult.hasPrefix("OK") ? Color.mayaCyan : .orange)
            }
        }
        .padding(.vertical, 2)
    }

    private var capabilitiesAndFitbitSection: some View {
        Section {
            Toggle("Recherche Google en temps réel", isOn: $settings.webSearchEnabled)
                .tint(Color.mayaCyan)

            VStack(alignment: .leading, spacing: 4) {
                Text("Nom du Raccourci Apple Réveil")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Maya Réveil", text: $settings.alarmShortcutName)
                    .autocorrectionDisabled()
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Google Health / Fitbit (Google Cloud OAuth)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(isFitbitConnected ? "Connecté" : "Non connecté")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isFitbitConnected ? Color.mayaCyan : .secondary)
                }

                TextField("ID client OAuth iOS (…apps.googleusercontent.com)", text: $settings.fitbitClientID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.callout.monospaced())

                HStack {
                    SecureField("Client Secret (vide si ID client iOS)", text: $fitbitSecretInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())

                    Button("Sauver") {
                        saveKey(fitbitSecretInput, for: .fitbitClientSecret, label: "Client Secret Google OAuth")
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.mayaAccent)
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Text("Bundle ID : com.maya.assistant")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = "com.maya.assistant"
                        fitbitStatusMessage = "Bundle ID com.maya.assistant copié."
                    } label: {
                        Label("Copier", systemImage: "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.mayaAccent)
                }

                HStack(spacing: 12) {
                    if isFitbitConnected {
                        Button("Tester Google Health") {
                            Task { await testFitbitConnection() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.mayaAccent)
                        .foregroundStyle(.white)
                        .controlSize(.small)

                        Button("Déconnecter", role: .destructive) {
                            controller.fitbitService.disconnect()
                            isFitbitConnected = false
                            fitbitStatusMessage = "Compte Google Health déconnecté."
                        }
                        .controlSize(.small)
                    } else {
                        Button {
                            Task { await connectFitbit() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "heart.text.square.fill")
                                Text(isConnectingFitbit ? "Connexion…" : "Connecter Google Health / Fitbit")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.mayaAccent)
                        .foregroundStyle(.white)
                        .controlSize(.small)
                        .disabled(isConnectingFitbit)
                    }
                }

                if let fitbitStatusMessage {
                    Text(fitbitStatusMessage)
                        .font(.caption)
                        .foregroundStyle(fitbitStatusMessage.contains("connecté") || fitbitStatusMessage.contains("copié") || fitbitStatusMessage.hasPrefix("Données") ? Color.mayaAccent : .orange)
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text("Pouvoirs, Réveils & Google Health / Fitbit")
        } footer: {
            Text("Dans Google Cloud Console : 1) Active « Google Health API » dans Bibliothèque. 2) Crée un ID client OAuth 2.0 de type iOS avec Bundle ID = com.maya.assistant et colle-le ci-dessus (aucun secret requis pour iOS). 3) Ajoute ton Gmail dans Écran de consentement OAuth → Utilisateurs tests.")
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

            if settings.ttsEngine == .kokoro {
                VStack(alignment: .leading, spacing: 6) {
                    Text("URL du serveur Kokoro (PC local / Tailscale)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("http://100.xx.xx.xx:8880", text: $settings.kokoroBaseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.callout.monospaced())
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Voix Kokoro (défaut : ff_siwis)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("ff_siwis", text: $settings.kokoroVoiceID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Vitesse Kokoro")
                        Spacer()
                        Text(String(format: "%.2fx", settings.kokoroSpeed))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.kokoroSpeed, in: 0.70...1.50, step: 0.05)
                        .tint(Color.mayaAccent)
                }

                keyRow(
                    title: "Token Kokoro (optionnel si tunnel public)",
                    placeholder: "Laisser vide en Wi-Fi / Tailscale",
                    text: $kokoroKeyInput,
                    keychainKey: .kokoroAPIKey
                )

                Button {
                    Task { await fetchKokoroVoices() }
                } label: {
                    HStack {
                        Label("Charger les voix du serveur Kokoro", systemImage: "arrow.clockwise")
                        Spacer()
                        if isLoadingKokoroVoices {
                            ProgressView().tint(Color.mayaAccent)
                        }
                    }
                }
                .foregroundStyle(Color.mayaAccent)

                if !kokoroVoices.isEmpty {
                    Picker("Voix détectées sur Kokoro", selection: $settings.kokoroVoiceID) {
                        ForEach(kokoroVoices, id: \.self) { voice in
                            Text(voice).tag(voice)
                        }
                    }
                }

                if let kokoroVoicesStatus {
                    Text(kokoroVoicesStatus)
                        .font(.caption)
                        .foregroundStyle(kokoroVoicesStatus.hasPrefix("OK") ? Color.mayaAccent : .orange)
                }
            }

            Toggle("Sons de retour (TUM & recherche)", isOn: $settings.soundCuesEnabled)
                .tint(Color.mayaCyan)

            Button {
                controller.testCurrentVoice()
            } label: {
                HStack {
                    Spacer()
                    Label("Tester la voix", systemImage: "speaker.wave.2")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .padding(.vertical, 6)
            }
            .foregroundStyle(.white)
            .listRowBackground(Color.mayaAccent)
        } header: {
            Text("Voix")
        } footer: {
            Text("Apple (gratuit intégré), ElevenLabs ou Kokoro local sur ton PC (voix Siwis : ff_siwis, via Wi-Fi ou Tailscale 4G/5G). Si ElevenLabs n'a plus de crédits ou si ton PC Kokoro est éteint, Maya bascule automatiquement sur ta voix Apple.")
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

                Label("« Dis Siri, désactive Maya »", systemImage: "mic.slash.circle")
                    .foregroundStyle(.orange)
                Text("Coupe le micro, la veille et la session audio sans ouvrir l'application.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider().padding(.vertical, 4)

                Label("« Maya, désactive-toi »", systemImage: "power")
                    .foregroundStyle(.red)
                Text("À voix haute : coupe le micro et ferme complètement l'application.")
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
                .tint(Color.mayaAccent)
                .foregroundStyle(.white)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Actions

    private func loadInitialState() {
        vertexKeyInput = controller.keychain.load(.vertexAPIKey) ?? ""
        elevenLabsKeyInput = controller.keychain.load(.elevenLabsAPIKey) ?? ""
        kokoroKeyInput = controller.keychain.load(.kokoroAPIKey) ?? ""
        fitbitSecretInput = controller.keychain.load(.fitbitClientSecret) ?? ""
        appleVoices = SpeechSynthesisService.availableFrenchAppleVoices()
        isFitbitConnected = controller.fitbitService.isConnected
    }

    private func pasteVertexFromClipboard() {
        guard let pasted = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pasted.isEmpty else {
            vertexTestResult = "Le presse-papiers est vide."
            return
        }
        vertexKeyInput = pasted
        if let sa = GoogleServiceAccountCredentials.parse(from: pasted) {
            saveKey(pasted, for: .vertexAPIKey, label: "Compte de service (\(sa.projectID))")
            vertexTestResult = nil
        } else {
            saveKey(pasted, for: .vertexAPIKey, label: "Clé API Vertex AI")
            vertexTestResult = nil
        }
    }

    private func testVertexConnection() async {
        isTestingVertex = true
        vertexTestResult = nil
        let credential = controller.keychain.load(.vertexAPIKey) ?? vertexKeyInput
        let config = AIRequestConfig(
            model: settings.vertexModel,
            fallbackEnabled: settings.vertexFallbackEnabled,
            fallbackModel: settings.vertexFallbackModel,
            apiKey: credential,
            userFirstName: settings.userFirstName,
            webSearchEnabled: false,
            toolsEnabled: false
        )
        do {
            let reply = try await controller.aiService.generateReply(
                history: [AIChatTurn(role: .user, text: "Réponds simplement : Connexion réussie.")],
                config: config
            )
            vertexTestResult = "OK (\(reply.usedModel)) : \(reply.text)"
        } catch {
            vertexTestResult = error.localizedDescription
        }
        isTestingVertex = false
    }

    private func connectFitbit() async {
        isConnectingFitbit = true
        fitbitStatusMessage = nil
        let secretTrimmed = fitbitSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secretTrimmed.isEmpty {
            try? controller.keychain.save(secretTrimmed, for: .fitbitClientSecret)
        }
        do {
            try await controller.fitbitService.connect(
                clientID: settings.fitbitClientID,
                clientSecret: secretTrimmed.isEmpty ? controller.keychain.load(.fitbitClientSecret) : secretTrimmed
            )
            isFitbitConnected = controller.fitbitService.isConnected
            fitbitStatusMessage = "Compte Google Fitbit connecté !"
        } catch {
            fitbitStatusMessage = error.localizedDescription
        }
        isConnectingFitbit = false
    }

    private func testFitbitConnection() async {
        fitbitStatusMessage = "Lecture des données du jour…"
        do {
            let summary = try await controller.fitbitService.fetchHealthSummary(
                date: "today",
                clientID: settings.fitbitClientID
            )
            fitbitStatusMessage = summary.formattedSummary
        } catch {
            fitbitStatusMessage = error.localizedDescription
        }
    }

    private func saveKey(_ value: String, for key: KeychainKey, label: String) {
        do {
            try controller.keychain.save(value, for: key)
            if key == .elevenLabsAPIKey {
                controller.speechSynthesis.resetElevenLabsQuotaCooldown()
            }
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

    private func fetchKokoroVoices() async {
        let baseURL = settings.kokoroBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else {
            kokoroVoicesStatus = "Saisis d'abord l'URL de ton serveur Kokoro (ex. http://100.xx.xx.xx:8880)."
            return
        }
        isLoadingKokoroVoices = true
        kokoroVoicesStatus = nil
        let token = kokoroKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            try? controller.keychain.save(token, for: .kokoroAPIKey)
        }
        do {
            let voices = try await controller.speechSynthesis.fetchKokoroVoices(
                baseURL: baseURL,
                apiKey: token.isEmpty ? controller.keychain.load(.kokoroAPIKey) : token
            )
            kokoroVoices = voices
            if voices.contains("ff_siwis") && settings.kokoroVoiceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.kokoroVoiceID = "ff_siwis"
            }
            kokoroVoicesStatus = "OK — \(voices.count) voix détectée(s) sur ton serveur Kokoro."
        } catch {
            kokoroVoicesStatus = error.localizedDescription
        }
        isLoadingKokoroVoices = false
    }
}
