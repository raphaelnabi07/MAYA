import SwiftData
import SwiftUI

struct VoiceProfilesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \VoiceProfile.name)
    private var profiles: [VoiceProfile]

    @ObservedObject var controller: MayaAssistantController
    @StateObject private var recorder = VoiceEnrollmentRecorder()

    @State private var showingAddSheet = false
    @State private var reinforcingProfile: VoiceProfile?
    @State private var editingProfile: VoiceProfile?
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let statusMessage {
                    Section {
                        Label(statusMessage, systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(Color.mayaAccent)
                    }
                    .listRowBackground(Color.mayaCard)
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    .listRowBackground(Color.mayaCard)
                }

                Section {
                    if profiles.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Aucune voix enregistrée")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Enregistre ta voix et celle de tes proches (4 secondes chacun) pour que Maya reconnaisse automatiquement qui lui parle et personnalise sa mémoire.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(profiles) { profile in
                            voiceProfileRow(profile)
                        }
                        .onDelete(perform: deleteProfiles)
                    }
                } header: {
                    Text("Personnes reconnues (\(profiles.count))")
                } footer: {
                    Text("100 % local sur ton iPhone. Enregistrer 2 à 3 échantillons par personne (iPhone ou Ray-Ban Meta) améliore nettement la précision.")
                }
                .listRowBackground(Color.mayaCard)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Voix connues")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.mayaAccent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        statusMessage = nil
                        errorMessage = nil
                        showingAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .foregroundStyle(Color.mayaAccent)
                    }
                    .accessibilityLabel("Ajouter une voix")
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                VoiceEnrollmentSheet(
                    controller: controller,
                    recorder: recorder,
                    existingProfile: nil
                ) { message in
                    statusMessage = message
                }
                .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
            .sheet(item: $reinforcingProfile) { profile in
                VoiceEnrollmentSheet(
                    controller: controller,
                    recorder: recorder,
                    existingProfile: profile
                ) { message in
                    statusMessage = message
                }
                .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
            .sheet(item: $editingProfile) { profile in
                VoiceProfileEditSheet(profile: profile) { message in
                    statusMessage = message
                }
                .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
        }
    }

    private func voiceProfileRow(_ profile: VoiceProfile) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "person.wave.2")
                .font(.body)
                .foregroundStyle(Color.mayaAccent)
                .frame(width: 30, height: 30)
                .background(Color.mayaAccent.opacity(0.14), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(profile.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    if !profile.relationship.isEmpty {
                        Text(profile.relationship)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.mayaCardSub, in: Capsule())
                    }
                }
                Text("\(profile.sampleCount) échantillon\(profile.sampleCount > 1 ? "s" : "") vocal\(profile.sampleCount > 1 ? "s" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                statusMessage = nil
                errorMessage = nil
                editingProfile = profile
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.bordered)
            .tint(.secondary)
            .controlSize(.small)
            .accessibilityLabel("Modifier \(profile.name)")

            Button("Renforcer") {
                statusMessage = nil
                errorMessage = nil
                reinforcingProfile = profile
            }
            .buttonStyle(.bordered)
            .tint(Color.mayaAccent)
            .controlSize(.small)
        }
        .padding(.vertical, 3)
    }

    private func deleteProfiles(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(profiles[index])
        }
        try? modelContext.save()
    }
}

private struct VoiceEnrollmentSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @ObservedObject var controller: MayaAssistantController
    @ObservedObject var recorder: VoiceEnrollmentRecorder
    let existingProfile: VoiceProfile?
    let onCompleted: (String) -> Void

    @State private var name: String = ""
    @State private var relationship: String = ""
    @State private var localError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Prénom (ex. Raphaël, Sarah)", text: $name)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()

                    TextField("Lien / rôle (optionnel, ex. Propriétaire, Amie)", text: $relationship)
                        .textInputAutocapitalization(.sentences)
                } header: {
                    Text("Identité")
                }
                .listRowBackground(Color.mayaCard)

                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Phrase suggérée à lire naturellement :")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text("« Bonjour Maya, je m'appelle \(name.trimmingCharacters(in: .whitespaces).isEmpty ? "…" : name.trimmingCharacters(in: .whitespaces)), j'enregistre ma voix pour que tu me reconnaisses facilement. »")
                            .font(.callout)
                            .foregroundStyle(.primary)

                        if recorder.isRecording {
                            VStack(spacing: 8) {
                                ProgressView(value: recorder.progress)
                                    .tint(Color.mayaAccent)

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.mayaCardSub)
                                        Capsule()
                                            .fill(Color.mayaAccent)
                                            .frame(width: max(8, geo.size.width * CGFloat(recorder.liveLevel)))
                                    }
                                }
                                .frame(height: 6)

                                Text("Enregistrement en cours… Parlez normalement.")
                                    .font(.caption)
                                    .foregroundStyle(Color.mayaAccent)
                            }
                        }

                        Button {
                            Task { await runRecording() }
                        } label: {
                            HStack {
                                Spacer()
                                Label(
                                    recorder.isRecording ? "Écoute en cours…" : "Enregistrer un échantillon (4 s)",
                                    systemImage: recorder.isRecording ? "waveform" : "mic"
                                )
                                .font(.subheadline.weight(.semibold))
                                Spacer()
                            }
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.mayaAccent)
                        .foregroundStyle(.white)
                        .disabled(recorder.isRecording || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if let localError {
                            Text(localError)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Empreinte vocale")
                }
                .listRowBackground(Color.mayaCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle(existingProfile == nil ? "Nouvelle voix" : "Renforcer \(existingProfile?.name ?? "")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        recorder.stopRecording()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let existingProfile {
                    name = existingProfile.name
                    relationship = existingProfile.relationship
                }
            }
            .onDisappear {
                recorder.stopRecording()
            }
        }
    }

    private func runRecording() async {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRel = relationship.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }

        localError = nil
        let wasStandby = controller.suspendListeningForVoiceEnrollment()
        defer {
            controller.resumeListeningAfterVoiceEnrollment(wasStandby: wasStandby)
        }

        do {
            let newEmbedding = try await recorder.recordVoiceprint(durationSeconds: 4.0)
            if let existing = existingProfile {
                let merged = SpeakerFeatureExtractor.mergeVoiceprint(
                    existing: existing.embedding,
                    existingCount: existing.sampleCount,
                    newSample: newEmbedding
                )
                existing.name = cleanName
                existing.embedding = merged
                existing.sampleCount += 1
                existing.relationship = cleanRel
                existing.updatedAt = Date()
                try? modelContext.save()
                onCompleted("Empreinte vocale de \(existing.name) renforcée (\(existing.sampleCount) échantillons).")
            } else {
                let profile = VoiceProfile(
                    name: cleanName,
                    relationship: cleanRel,
                    embedding: newEmbedding,
                    sampleCount: 1
                )
                modelContext.insert(profile)
                try? modelContext.save()
                onCompleted("Voix de \(cleanName) enregistrée.")
            }
            dismiss()
        } catch {
            localError = error.localizedDescription
        }
    }
}

private struct VoiceProfileEditSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let profile: VoiceProfile
    let onSaved: (String) -> Void

    @State private var name: String = ""
    @State private var relationship: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Prénom (ex. Raphaël)", text: $name)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()

                    TextField("Lien / rôle (ex. Propriétaire, Ami, Collègue)", text: $relationship)
                        .textInputAutocapitalization(.sentences)
                } header: {
                    Text("Modifier la personne")
                } footer: {
                    Text("L'empreinte vocale enregistrée (\(profile.sampleCount) échantillon\(profile.sampleCount > 1 ? "s" : "")) est conservée intacte.")
                }
                .listRowBackground(Color.mayaCard)

                Section {
                    Button("Supprimer cette personne", role: .destructive) {
                        let removedName = profile.name
                        modelContext.delete(profile)
                        try? modelContext.save()
                        onSaved("Profil vocal de \(removedName) supprimé.")
                        dismiss()
                    }
                }
                .listRowBackground(Color.mayaCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Modifier \(profile.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanName.isEmpty else { return }
                        profile.name = cleanName
                        profile.relationship = relationship.trimmingCharacters(in: .whitespacesAndNewlines)
                        profile.updatedAt = Date()
                        try? modelContext.save()
                        onSaved("Profil mis à jour : \(cleanName).")
                        dismiss()
                    }
                    .foregroundStyle(Color.mayaAccent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                name = profile.name
                relationship = profile.relationship
            }
        }
    }
}
