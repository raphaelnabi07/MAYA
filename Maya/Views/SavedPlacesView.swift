import SwiftData
import SwiftUI

struct SavedPlacesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SavedPlace.name)
    private var places: [SavedPlace]

    @ObservedObject var controller: MayaAssistantController

    @State private var showingAddPlace = false
    @State private var placeName = ""
    @State private var isCapturingGPS = false
    @State private var statusError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if places.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Aucun lieu favori")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Enregistre Maison, Travail ou Salle pour pouvoir dire « Maya, rappelle-moi d'acheter du lait quand j'arrive à la maison ».")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(places) { place in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(place.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(place.address)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                        .onDelete(perform: deletePlaces)
                    }
                } header: {
                    Text("Lieux favoris (\(places.count))")
                } footer: {
                    Text("Les rappels géolocalisés utilisent un rayon de 150 m autour du lieu enregistré.")
                }
                .listRowBackground(Color.mayaCard)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Lieux favoris")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.mayaAccent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        placeName = ""
                        statusError = nil
                        showingAddPlace = true
                    } label: {
                        Image(systemName: "plus")
                            .foregroundStyle(Color.mayaAccent)
                    }
                    .accessibilityLabel("Ajouter un lieu")
                }
            }
            .sheet(isPresented: $showingAddPlace) {
                NavigationStack {
                    Form {
                        Section {
                            TextField("Nom du lieu (ex. Maison, Travail, Salle)", text: $placeName)
                                .textInputAutocapitalization(.words)

                            Button {
                                Task { await saveCurrentGPSAsPlace() }
                            } label: {
                                HStack {
                                    Spacer()
                                    if isCapturingGPS {
                                        ProgressView().tint(.white)
                                    } else {
                                        Label("Enregistrer ma position GPS actuelle", systemImage: "location.fill")
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.mayaAccent)
                            .foregroundStyle(.white)
                            .disabled(isCapturingGPS || placeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            if let statusError {
                                Text(statusError)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .listRowBackground(Color.mayaCard)
                    }
                    .scrollContentBackground(.hidden)
                    .background(Color.mayaBackground)
                    .navigationTitle("Nouveau lieu")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Annuler") { showingAddPlace = false }
                        }
                    }
                }
                .preferredColorScheme(controller.settings.themeMode.colorScheme)
            }
        }
    }

    private func saveCurrentGPSAsPlace() async {
        let clean = placeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        isCapturingGPS = true
        statusError = nil
        defer { isCapturingGPS = false }

        do {
            let loc = try await controller.locationService.fetchCurrentLocation()
            let place = SavedPlace(
                name: clean,
                address: loc.formattedAddress,
                latitude: loc.latitude,
                longitude: loc.longitude
            )
            modelContext.insert(place)
            try? modelContext.save()
            showingAddPlace = false
        } catch {
            statusError = error.localizedDescription
        }
    }

    private func deletePlaces(at offsets: IndexSet) {
        for idx in offsets {
            modelContext.delete(places[idx])
        }
        try? modelContext.save()
    }
}
