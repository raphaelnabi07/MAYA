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
    @State private var newTitle = ""
    @State private var newBody = ""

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
            .navigationTitle(selectedTab == 0 ? "Notes Maya" : "Mémoire Maya")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.mayaCyan)
                }
                if selectedTab == 0 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            newTitle = ""
                            newBody = ""
                            showingNewNote = true
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(Color.mayaCyan)
                        }
                        .accessibilityLabel("Nouvelle note")
                    }
                }
            }
            .sheet(isPresented: $showingNewNote) {
                newNoteSheet
            }
        }
    }

    @ViewBuilder
    private var notesTabContent: some View {
        if notes.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "note.text")
                    .font(.system(size: 38))
                    .foregroundStyle(Color.mayaCyan.opacity(0.75))
                Text("Aucune note")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Dis « Maya, note que je dois acheter du café » ou ajoute une note ici.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
        } else {
            List {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(note.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text(note.updatedAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(note.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                    }
                    .padding(.vertical, 4)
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
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 38))
                    .foregroundStyle(Color.mayaCyan.opacity(0.75))
                Text("Aucun souvenir enregistré")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Dis « Maya, retiens que je prends mon café sans sucre » pour que Maya s'en souvienne dans toutes tes futures conversations.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
        } else {
            List {
                ForEach(memories) { memory in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(memory.fact)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                        Text(memory.createdAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.mayaCard)
                    .listRowSeparatorTint(Color.mayaCardBorder)
                }
                .onDelete(perform: deleteMemories)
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
                    .foregroundStyle(Color.mayaCyan)
                }
            }
        }
        .preferredColorScheme(.dark)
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
