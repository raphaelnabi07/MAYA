import SwiftData
import SwiftUI

struct NotesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \MayaNote.updatedAt, order: .reverse)
    private var notes: [MayaNote]
    @Query(sort: \MayaMemory.createdAt, order: .reverse)
    private var memories: [MayaMemory]

    @State private var selectedTab: Int = 0
    @State private var showingNewNote = false
    @State private var showingNewMemory = false
    @State private var newTitle = ""
    @State private var newBody = ""
    @State private var newMemoryFact = ""
    @State private var newMemorySpeaker = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Color.mayaBackground.ignoresSafeArea()

                VStack(spacing: 0) {
                    Picker("Section", selection: $selectedTab) {
                        Text("Notes (\(notes.count))").tag(0)
                        Text("Mémoire (\(memories.count))").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if selectedTab == 0 {
                        notesTabContent
                    } else {
                        memoriesTabContent
                    }
                }
            }
            .navigationTitle("Notes & Mémoire")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.mayaAccent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if selectedTab == 0 {
                            newTitle = ""
                            newBody = ""
                            showingNewNote = true
                        } else {
                            newMemoryFact = ""
                            newMemorySpeaker = ""
                            showingNewMemory = true
                        }
                    } label: {
                        Image(systemName: "plus")
                            .foregroundStyle(Color.mayaAccent)
                    }
                    .accessibilityLabel(selectedTab == 0 ? "Nouvelle note" : "Nouveau souvenir")
                }
            }
            .sheet(isPresented: $showingNewNote) {
                newNoteSheet
            }
            .sheet(isPresented: $showingNewMemory) {
                newMemorySheet
            }
        }
    }

    @ViewBuilder
    private var notesTabContent: some View {
        if notes.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "doc.text")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Aucune note")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Dites « Maya, note que je dois acheter du café » ou appuyez sur + en haut à droite.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
        } else {
            List {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(note.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text(note.updatedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Text(note.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                    }
                    .padding(.vertical, 3)
                    .listRowBackground(Color.mayaCard)
                    .listRowSeparatorTint(Color.mayaCardBorder)
                }
                .onDelete(perform: deleteNotes)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private var memoriesTabContent: some View {
        if memories.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Aucun souvenir enregistré")
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text("Dites « Maya, retiens que je prends mon café sans sucre » pour mémoriser durablement un fait.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
        } else {
            List {
                Section {
                    ForEach(memories) { memory in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(memory.fact)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            HStack(spacing: 6) {
                                if !memory.speakerName.isEmpty {
                                    Text(memory.speakerName)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.mayaAccent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.mayaAccent.opacity(0.14), in: Capsule())
                                }
                                if !memory.category.isEmpty && memory.category != "général" {
                                    Text(memory.category)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.mayaCardSub, in: Capsule())
                                }
                                Spacer()
                                Text(memory.createdAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.vertical, 3)
                        .listRowBackground(Color.mayaCard)
                        .listRowSeparatorTint(Color.mayaCardBorder)
                    }
                    .onDelete(perform: deleteMemories)
                } footer: {
                    Text("Balayez vers la gauche pour supprimer un souvenir.")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
    }

    private var newNoteSheet: some View {
        NavigationStack {
            Form {
                TextField("Titre", text: $newTitle)
                    .listRowBackground(Color.mayaCard)
                TextEditor(text: $newBody)
                    .frame(minHeight: 140)
                    .listRowBackground(Color.mayaCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Nouvelle note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { showingNewNote = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        let cleanBody = newBody.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanBody.isEmpty || !cleanTitle.isEmpty else { return }
                        let note = MayaNote(
                            title: cleanTitle.isEmpty ? TextProcessing.makeConversationTitle(from: cleanBody, maxLength: 36) : cleanTitle,
                            body: cleanBody.isEmpty ? cleanTitle : cleanBody
                        )
                        modelContext.insert(note)
                        try? modelContext.save()
                        showingNewNote = false
                    }
                    .foregroundStyle(Color.mayaAccent)
                }
            }
        }
    }

    private var newMemorySheet: some View {
        NavigationStack {
            Form {
                TextField("Information à retenir (ex. Prend son café sans sucre)", text: $newMemoryFact)
                    .listRowBackground(Color.mayaCard)
                TextField("Personne concernée (optionnel, ex. Raphaël)", text: $newMemorySpeaker)
                    .textInputAutocapitalization(.words)
                    .listRowBackground(Color.mayaCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Nouveau souvenir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { showingNewMemory = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        let cleanFact = newMemoryFact.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanFact.isEmpty else { return }
                        let mem = MayaMemory(
                            fact: cleanFact,
                            category: "manuel",
                            speakerName: newMemorySpeaker.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        modelContext.insert(mem)
                        try? modelContext.save()
                        showingNewMemory = false
                    }
                    .foregroundStyle(Color.mayaAccent)
                }
            }
        }
    }

    private func deleteNotes(at offsets: IndexSet) {
        for idx in offsets {
            modelContext.delete(notes[idx])
        }
        try? modelContext.save()
    }

    private func deleteMemories(at offsets: IndexSet) {
        for idx in offsets {
            modelContext.delete(memories[idx])
        }
        try? modelContext.save()
    }
}
