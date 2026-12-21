import SwiftData
import SwiftUI

struct NotesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \MayaNote.updatedAt, order: .reverse)
    private var notes: [MayaNote]

    @State private var showingNewNote = false
    @State private var newTitle = ""
    @State private var newBody = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Color.mayaBackground.ignoresSafeArea()

                if notes.isEmpty {
                    VStack(spacing: 12) {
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
            .navigationTitle("Notes Maya")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.mayaCyan)
                }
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
            .sheet(isPresented: $showingNewNote) {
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
        }
    }

    private func deleteNotes(at offsets: IndexSet) {
        for idx in offsets {
            modelContext.delete(notes[idx])
        }
        try? modelContext.save()
    }
}
