import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct MealsAndHealthView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \MealEntry.createdAt, order: .reverse)
    private var meals: [MealEntry]
    @Query(sort: \HabitEntry.createdAt, order: .reverse)
    private var habits: [HabitEntry]
    @Query(sort: \SavedSpot.createdAt, order: .reverse)
    private var spots: [SavedSpot]

    @ObservedObject var controller: MayaAssistantController

    @State private var selectedTab: Int = 0
    @State private var copiedMealID: UUID?
    @State private var selectedPhotoPickerItem: PhotosPickerItem?
    @State private var isAnalyzingMeal = false
    @State private var analysisError: String?
    @State private var zoomImage: ZoomableMealImage?
    @State private var showingManualMeal = false
    @State private var manualName = ""
    @State private var manualKcal = ""
    @State private var manualProtein = ""
    @State private var manualCarbs = ""
    @State private var manualFat = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Color.mayaBackground.ignoresSafeArea()

                VStack(spacing: 0) {
                    Picker("Section", selection: $selectedTab) {
                        Text("Repas (\(meals.count))").tag(0)
                        Text("Habitudes").tag(1)
                        Text("Parking").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if selectedTab == 0 {
                        mealsTabContent
                    } else if selectedTab == 1 {
                        habitsTabContent
                    } else {
                        parkingTabContent
                    }
                }
            }
            .navigationTitle("Repas & Suivi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                        .foregroundStyle(Color.mayaAccent)
                }
                if selectedTab == 0 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            PhotosPicker(selection: $selectedPhotoPickerItem, matching: .images) {
                                Label("Analyser une photo de la galerie", systemImage: "photo")
                            }
                            Button {
                                manualName = ""
                                manualKcal = ""
                                manualProtein = ""
                                manualCarbs = ""
                                manualFat = ""
                                showingManualMeal = true
                            } label: {
                                Label("Ajouter un repas manuellement", systemImage: "square.and.pencil")
                            }
                        } label: {
                            Image(systemName: "plus")
                                .foregroundStyle(Color.mayaAccent)
                        }
                        .accessibilityLabel("Ajouter un repas")
                    }
                }
            }
            .onChange(of: selectedPhotoPickerItem) { _, newItem in
                guard let newItem else { return }
                Task { await analyzePickedPhoto(newItem) }
            }
            .sheet(item: $zoomImage) { item in
                ZStack {
                    Color.black.ignoresSafeArea()
                    Image(uiImage: item.image)
                        .resizable()
                        .scaledToFit()
                        .padding()
                }
            }
            .sheet(isPresented: $showingManualMeal) {
                manualMealSheet
            }
        }
    }

    // MARK: - Tab 1: Photographed Meals (Ready for Google Health)

    private var mealsTabContent: some View {
        List {
            todayTotalsSection

            if isAnalyzingMeal {
                Section {
                    HStack(spacing: 10) {
                        ProgressView().tint(Color.mayaAccent)
                        Text("Analyse nutritionnelle du repas en cours…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.mayaCard)
            }

            if let analysisError {
                Section {
                    Label(analysisError, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                .listRowBackground(Color.mayaCard)
            }

            if meals.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Aucun repas photographié")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Dis « Maya, analyse ce repas » devant ton assiette (ou appuie sur + en haut) pour enregistrer photo, calories et macros afin de les reporter facilement dans Google Health.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.mayaCard)
            } else {
                ForEach(groupedMealsByDay, id: \.dayTitle) { group in
                    Section {
                        ForEach(group.entries) { meal in
                            MealRowCard(
                                meal: meal,
                                isCopied: copiedMealID == meal.id,
                                onTapPhoto: { img in zoomImage = ZoomableMealImage(image: img) },
                                onCopyGoogleHealth: { copyMealToClipboard(meal) }
                            )
                            .listRowBackground(Color.mayaCard)
                            .listRowSeparatorTint(Color.mayaCardBorder)
                        }
                        .onDelete { offsets in
                            deleteMeals(offsets, in: group.entries)
                        }
                    } header: {
                        HStack {
                            Text(group.dayTitle)
                            Spacer()
                            Text("\(group.totalCalories) kcal")
                                .foregroundStyle(Color.mayaAccent)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private var todayTotalsSection: some View {
        let start = Calendar.current.startOfDay(for: Date())
        let today = meals.filter { $0.createdAt >= start }
        let kcal = today.reduce(0) { $0 + $1.calories }
        let protein = today.reduce(0) { $0 + $1.proteinGrams }
        let carbs = today.reduce(0) { $0 + $1.carbsGrams }
        let fat = today.reduce(0) { $0 + $1.fatGrams }

        return Section {
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Aujourd'hui")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Spacer()
                    Text("\(kcal) kcal")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Color.mayaAccent)
                        .monospacedDigit()
                }

                HStack(spacing: 8) {
                    macroChip(label: "Protéines", value: "\(protein) g")
                    macroChip(label: "Glucides", value: "\(carbs) g")
                    macroChip(label: "Lipides", value: "\(fat) g")
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(Color.mayaCard)
    }

    private func macroChip(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(Color.mayaCardSub, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Tab 2: Hydration & Habits

    private var habitsTabContent: some View {
        let start = Calendar.current.startOfDay(for: Date())
        let waterToday = habits
            .filter { $0.createdAt >= start && ($0.habitType.contains("eau") || $0.habitType.contains("hydrat")) }
            .reduce(0.0) { $0 + $1.quantity }
        let goal = controller.settings.dailyWaterGoal
        let progress = goal > 0 ? min(1.0, waterToday / Double(goal)) : 0

        return List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Hydratation du jour", systemImage: "drop")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(Int(round(waterToday))) / \(goal) verres")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.mayaAccent)
                            .monospacedDigit()
                    }

                    ProgressView(value: progress)
                        .tint(Color.mayaAccent)

                    HStack(spacing: 10) {
                        Button {
                            quickLogHabit(type: "eau", quantity: 1, unit: "verre")
                        } label: {
                            Label("+1 verre d'eau", systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.mayaAccent)
                        .foregroundStyle(.white)
                        .controlSize(.small)

                        Button {
                            quickLogHabit(type: "sport", quantity: 1, unit: "séance")
                        } label: {
                            Label("+1 sport", systemImage: "figure.run")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(Color.mayaAccent)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Suivi rapide")
            } footer: {
                Text("À voix haute : « Maya, j'ai bu un verre d'eau » ou « J'ai fait ma séance de sport ».")
            }
            .listRowBackground(Color.mayaCard)

            Section {
                if habits.isEmpty {
                    Text("Aucune habitude enregistrée.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(habits.prefix(30)) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.habitType.capitalized)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                if !item.note.isEmpty {
                                    Text(item.note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(Int(round(item.quantity))) \(item.unit)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.mayaAccent)
                                Text(item.createdAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .listRowBackground(Color.mayaCard)
                    }
                    .onDelete(perform: deleteHabits)
                }
            } header: {
                Text("Historique")
            }
            .listRowBackground(Color.mayaCard)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 3: Saved Car / Parking Spots

    private var parkingTabContent: some View {
        List {
            if spots.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Aucune place enregistrée")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("Dis « Maya, retiens où j'ai garé ma voiture » pour sauvegarder une photo et la position GPS exacte.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(Color.mayaCard)
            } else {
                Section {
                    ForEach(spots) { spot in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                if let data = spot.imageData, let uiImage = UIImage(data: data) {
                                    Button {
                                        zoomImage = ZoomableMealImage(image: uiImage)
                                    } label: {
                                        Image(uiImage: uiImage)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 64, height: 64)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Image(systemName: "car")
                                        .font(.title3)
                                        .foregroundStyle(Color.mayaAccent)
                                        .frame(width: 64, height: 64)
                                        .background(Color.mayaCardSub, in: RoundedRectangle(cornerRadius: 12))
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(spot.label)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(spot.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(spot.createdAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }

                            Button {
                                Task {
                                    _ = await controller.contactsService.openWalkingDirections(
                                        latitude: spot.latitude,
                                        longitude: spot.longitude,
                                        label: spot.label
                                    )
                                }
                            } label: {
                                Label("Itinéraire piéton (Apple Plans)", systemImage: "figure.walk")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(Color.mayaAccent)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Color.mayaCard)
                    }
                    .onDelete(perform: deleteSpots)
                } header: {
                    Text("Places enregistrées")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Manual Meal Sheet & Actions

    private var manualMealSheet: some View {
        NavigationStack {
            Form {
                TextField("Nom du repas (ex. Salade César)", text: $manualName)
                    .listRowBackground(Color.mayaCard)
                TextField("Calories (kcal)", text: $manualKcal)
                    .keyboardType(.numberPad)
                    .listRowBackground(Color.mayaCard)
                TextField("Protéines (g)", text: $manualProtein)
                    .keyboardType(.numberPad)
                    .listRowBackground(Color.mayaCard)
                TextField("Glucides (g)", text: $manualCarbs)
                    .keyboardType(.numberPad)
                    .listRowBackground(Color.mayaCard)
                TextField("Lipides (g)", text: $manualFat)
                    .keyboardType(.numberPad)
                    .listRowBackground(Color.mayaCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.mayaBackground)
            .navigationTitle("Nouveau repas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { showingManualMeal = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        let cleanName = manualName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleanName.isEmpty else { return }
                        let entry = MealEntry(
                            name: cleanName,
                            mealType: MealNutritionParser.inferredMealType(for: Date()),
                            calories: Int(manualKcal) ?? 0,
                            proteinGrams: Int(manualProtein) ?? 0,
                            carbsGrams: Int(manualCarbs) ?? 0,
                            fatGrams: Int(manualFat) ?? 0
                        )
                        modelContext.insert(entry)
                        try? modelContext.save()
                        showingManualMeal = false
                    }
                    .foregroundStyle(Color.mayaAccent)
                }
            }
        }
    }

    private struct MealDayGroup {
        let dayTitle: String
        let entries: [MealEntry]
        var totalCalories: Int { entries.reduce(0) { $0 + $1.calories } }
    }

    private var groupedMealsByDay: [MealDayGroup] {
        let cal = Calendar.current
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateStyle = .medium
        df.timeStyle = .none

        var orderedKeys: [Date] = []
        var map: [Date: [MealEntry]] = [:]

        for meal in meals {
            let day = cal.startOfDay(for: meal.createdAt)
            if map[day] == nil {
                orderedKeys.append(day)
                map[day] = []
            }
            map[day]?.append(meal)
        }

        return orderedKeys.map { day in
            let title: String
            if cal.isDateInToday(day) {
                title = "Aujourd'hui"
            } else if cal.isDateInYesterday(day) {
                title = "Hier"
            } else {
                title = df.string(from: day)
            }
            return MealDayGroup(dayTitle: title, entries: map[day] ?? [])
        }
    }

    private func analyzePickedPhoto(_ item: PhotosPickerItem) async {
        isAnalyzingMeal = true
        analysisError = nil
        defer {
            isAnalyzingMeal = false
            selectedPhotoPickerItem = nil
        }

        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                analysisError = "Impossible de lire l'image sélectionnée."
                return
            }
            _ = try await controller.analyzeAndSaveMealFromImageData(data)
        } catch {
            analysisError = error.localizedDescription
        }
    }

    private func copyMealToClipboard(_ meal: MealEntry) {
        UIPasteboard.general.string = meal.googleHealthCopyText
        copiedMealID = meal.id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if copiedMealID == meal.id {
                copiedMealID = nil
            }
        }
    }

    private func quickLogHabit(type: String, quantity: Double, unit: String) {
        let entry = HabitEntry(habitType: type, quantity: quantity, unit: unit)
        modelContext.insert(entry)
        try? modelContext.save()
    }

    private func deleteMeals(_ offsets: IndexSet, in groupEntries: [MealEntry]) {
        for idx in offsets {
            modelContext.delete(groupEntries[idx])
        }
        try? modelContext.save()
    }

    private func deleteHabits(at offsets: IndexSet) {
        let slice = Array(habits.prefix(30))
        for idx in offsets where idx < slice.count {
            modelContext.delete(slice[idx])
        }
        try? modelContext.save()
    }

    private func deleteSpots(at offsets: IndexSet) {
        for idx in offsets {
            modelContext.delete(spots[idx])
        }
        try? modelContext.save()
    }
}

private struct ZoomableMealImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct MealRowCard: View {
    let meal: MealEntry
    let isCopied: Bool
    let onTapPhoto: (UIImage) -> Void
    let onCopyGoogleHealth: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let data = meal.imageData, let uiImage = UIImage(data: data) {
                    Button {
                        onTapPhoto(uiImage)
                    } label: {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.mayaCardBorder, lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                } else {
                    Image(systemName: "fork.knife")
                        .font(.title3)
                        .foregroundStyle(Color.mayaAccent)
                        .frame(width: 60, height: 60)
                        .background(Color.mayaCardSub, in: RoundedRectangle(cornerRadius: 12))
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(meal.mealType) · \(meal.createdAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.mayaAccent)
                            .textCase(.uppercase)
                        Spacer()
                        Text("\(meal.calories) kcal")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                    }

                    Text(meal.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Text("P \(meal.proteinGrams) g · G \(meal.carbsGrams) g · L \(meal.fatGrams) g")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if !meal.ingredientsSummary.isEmpty {
                Text(meal.ingredientsSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Button(action: onCopyGoogleHealth) {
                HStack(spacing: 6) {
                    Spacer()
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    Text(isCopied ? "Copié pour Google Health" : "Copier pour Google Health")
                    Spacer()
                }
                .font(.caption.weight(.semibold))
                .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .tint(Color.mayaAccent)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}
