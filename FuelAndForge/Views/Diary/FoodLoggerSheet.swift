import SwiftData
import SwiftUI

struct DraftPlateItem: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let brand: String?
    let barcode: String?
    let servingDescription: String
    let servings: Double
    let calories: Double
    let proteinGrams: Double
    let carbsGrams: Double
    let fatGrams: Double
    let source: FoodEntrySource
}

struct FoodLoggerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \MealPreset.usageCount, order: .reverse) private var presets: [MealPreset]

    let dayKey: String
    let yesterdayEntries: [FoodEntry]
    let settings: AppSettings
    let onOpenSettings: () -> Void
    let onDidLog: (String) -> Void

    enum LoggerSegment: String, CaseIterable, Identifiable {
        case presets = "Presets"
        case recents = "Recents"
        case search = "Search"
        var id: String { rawValue }
    }

    @State private var selectedSlot: MealSlot
    @State private var segment: LoggerSegment = .presets
    @State private var searchQuery: String = ""
    @State private var draftPlate: [DraftPlateItem] = []

    @State private var showAILogger = false
    @State private var showBarcodeScanner = false
    @State private var showQuickMacros = false
    @State private var showCopyPrev = false
    @State private var showCreatePreset = false

    init(
        dayKey: String,
        initialSlot: MealSlot,
        yesterdayEntries: [FoodEntry],
        settings: AppSettings,
        onOpenSettings: @escaping () -> Void,
        onDidLog: @escaping (String) -> Void
    ) {
        self.dayKey = dayKey
        self.yesterdayEntries = yesterdayEntries
        self.settings = settings
        self.onOpenSettings = onOpenSettings
        self.onDidLog = onDidLog
        _selectedSlot = State(initialValue: initialSlot)
    }

    private var recentSuggestions: [RecentFoodSuggestion] {
        RecentFoodsService.fetchSuggestions(
            query: segment == .search ? searchQuery : "",
            limit: 40,
            in: modelContext
        )
    }

    private var filteredPresets: [MealPreset] {
        let q = DayKey.normalizeName(searchQuery)
        if segment != .search || q.isEmpty { return presets }
        return presets.filter { $0.normalizedName.contains(q) }
    }

    private var draftTotals: (kcal: Int, p: Int, c: Int, f: Int) {
        let k = Int(draftPlate.reduce(0.0) { $0 + $1.calories }.rounded())
        let p = Int(draftPlate.reduce(0.0) { $0 + $1.proteinGrams }.rounded())
        let c = Int(draftPlate.reduce(0.0) { $0 + $1.carbsGrams }.rounded())
        let f = Int(draftPlate.reduce(0.0) { $0 + $1.fatGrams }.rounded())
        return (k, p, c, f)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 1. Thumb-Friendly Zero-Typing Quick-Action Row
                HStack(spacing: 10) {
                    quickTile(title: "AI Log", icon: "sparkles", tint: .purple) {
                        showAILogger = true
                    }
                    quickTile(title: "Barcode", icon: "barcode.viewfinder", tint: .blue) {
                        showBarcodeScanner = true
                    }
                    quickTile(title: "Copy Prev", icon: "doc.on.doc", tint: .teal) {
                        showCopyPrev = true
                    }
                    .disabled(yesterdayEntries.isEmpty)
                    .opacity(yesterdayEntries.isEmpty ? 0.45 : 1.0)
                    quickTile(title: "Quick", icon: "number.square", tint: .orange) {
                        showQuickMacros = true
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                // 2. Segment Control: Presets | Recents | Search
                Picker("Mode", selection: $segment) {
                    ForEach(LoggerSegment.allCases) { seg in
                        Text(seg.rawValue).tag(seg)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                if segment == .search {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search local foods & presets...", text: $searchQuery)
                            .textInputAutocapitalization(.never)
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemGroupedBackground)))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                // 3. Content List
                List {
                    switch segment {
                    case .presets:
                        presetsSection
                    case .recents:
                        recentsSection
                    case .search:
                        if !filteredPresets.isEmpty {
                            Section("Saved Presets") { presetsRows(filteredPresets) }
                        }
                        Section("Food History") {
                            recentsRows(recentSuggestions)
                        }
                        Section {
                            Button {
                                showQuickMacros = true
                            } label: {
                                Label("Create Custom Food Entry", systemImage: "plus.circle")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)

                // 4. Sticky Multi-Add Draft Plate Bar
                if !draftPlate.isEmpty {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(draftPlate.count) item\(draftPlate.count == 1 ? "" : "s") · \(draftTotals.kcal) kcal")
                                .font(.system(.subheadline, design: .rounded).weight(.bold))
                                .monospacedDigit()
                            Text("\(draftTotals.p)P · \(draftTotals.c)C · \(draftTotals.f)F")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Spacer()
                        Button("Clear") {
                            withAnimation { draftPlate.removeAll() }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                        Button("Log All") {
                            commitDraftPlate()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Menu {
                        ForEach(MealSlot.allCases) { slot in
                            Button {
                                selectedSlot = slot
                            } label: {
                                Label(slot.displayName, systemImage: slot.symbolName)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(selectedSlot.displayName)
                                .font(.headline)
                            Image(systemName: "chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showAILogger) {
                AILoggerView(
                    dayKey: dayKey,
                    mealSlot: selectedSlot,
                    settings: settings,
                    onOpenSettings: {
                        dismiss()
                        onOpenSettings()
                    },
                    onLogged: { msg in
                        onDidLog(msg)
                        dismiss()
                    }
                )
            }
            .sheet(isPresented: $showBarcodeScanner) {
                BarcodeScannerView(
                    dayKey: dayKey,
                    mealSlot: selectedSlot,
                    settings: settings,
                    onOpenSettings: {
                        dismiss()
                        onOpenSettings()
                    },
                    onLogged: { msg in
                        onDidLog(msg)
                        dismiss()
                    }
                )
            }
            .sheet(isPresented: $showQuickMacros) {
                QuickMacrosSheet(
                    dayKey: dayKey,
                    mealSlot: selectedSlot,
                    settings: settings,
                    onLogged: { msg in
                        onDidLog(msg)
                        dismiss()
                    }
                )
            }
            .sheet(isPresented: $showCopyPrev) {
                CopyPreviousDaySheet(
                    sourceDayKey: DayKey.adding(days: -1, to: dayKey) ?? dayKey,
                    destinationDayKey: dayKey,
                    sourceEntries: yesterdayEntries,
                    settings: settings,
                    onCopied: { count in
                        onDidLog("Copied \(count) item\(count == 1 ? "" : "s")")
                        dismiss()
                    }
                )
            }
            .sheet(isPresented: $showCreatePreset) {
                CreatePresetSheet(defaultSlot: selectedSlot)
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Subviews

    private func quickTile(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var presetsSection: some View {
        if presets.isEmpty {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark.circle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No Saved Meals Yet")
                        .font(.subheadline.weight(.semibold))
                    Text("Save staple meals for 1-tap logging, or tap Save Slot as Preset from any meal slot.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Create Meal Preset") { showCreatePreset = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }
        } else {
            Section {
                presetsRows(presets)
            } header: {
                HStack {
                    Text("Saved Meals")
                    Spacer()
                    Button("+ New") { showCreatePreset = true }
                        .font(.caption.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder
    private func presetsRows(_ items: [MealPreset]) -> some View {
        ForEach(items) { preset in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name).font(.subheadline.weight(.semibold))
                    Text("\(Int(preset.totalCalories.rounded())) kcal · \(Int(preset.totalProteinGrams.rounded()))P · \(Int(preset.totalCarbsGrams.rounded()))C · \(Int(preset.totalFatGrams.rounded()))F")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Button {
                    let clearedFast = FoodLogRepository.logPreset(
                        preset,
                        toDayKey: dayKey,
                        slot: selectedSlot,
                        settings: settings,
                        in: modelContext
                    )
                    onDidLog(clearedFast ? "Fast Day cleared — logged \(preset.name)" : "Logged \(preset.name)")
                    dismiss()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
            .swipeActions(edge: .trailing) {
                Button("Delete", role: .destructive) {
                    modelContext.delete(preset)
                    try? modelContext.save()
                }
            }
        }
    }

    @ViewBuilder
    private var recentsSection: some View {
        if recentSuggestions.isEmpty {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No Recent Foods Yet")
                        .font(.subheadline.weight(.semibold))
                    Text("Foods you log via AI, Barcode, or Quick Macros appear here ranked by frequency and recency.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }
        } else {
            Section("Frequent & Recent (Tap + to Multi-Add)") {
                recentsRows(recentSuggestions)
            }
        }
    }

    @ViewBuilder
    private func recentsRows(_ items: [RecentFoodSuggestion]) -> some View {
        ForEach(items) { item in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text("\(item.servingDescription) · \(Int(item.calories.rounded())) kcal (\(Int(item.proteinGrams.rounded()))P/\(Int(item.carbsGrams.rounded()))C/\(Int(item.fatGrams.rounded()))F)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .monospacedDigit()
                }
                Spacer()
                Button {
                    withAnimation(.snappy) {
                        draftPlate.append(DraftPlateItem(
                            name: item.name,
                            brand: item.brand,
                            barcode: item.barcode,
                            servingDescription: item.servingDescription,
                            servings: item.defaultServings,
                            calories: item.calories,
                            proteinGrams: item.proteinGrams,
                            carbsGrams: item.carbsGrams,
                            fatGrams: item.fatGrams,
                            source: .copied
                        ))
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func commitDraftPlate() {
        var clearedFast = false
        for item in draftPlate {
            let entry = FoodEntry(
                dayKey: dayKey,
                mealSlot: selectedSlot,
                name: item.name,
                brand: item.brand,
                source: item.source,
                barcode: item.barcode,
                servingDescription: item.servingDescription,
                servings: item.servings,
                calories: item.calories,
                proteinGrams: item.proteinGrams,
                carbsGrams: item.carbsGrams,
                fatGrams: item.fatGrams
            )
            if FoodLogRepository.logEntry(entry, settings: settings, in: modelContext) {
                clearedFast = true
            }
        }
        let msg = clearedFast
            ? "Fast Day cleared — logged \(draftPlate.count) items"
            : "Logged \(draftPlate.count) item\(draftPlate.count == 1 ? "" : "s") to \(selectedSlot.displayName)"
        onDidLog(msg)
        dismiss()
    }
}

// MARK: - Quick Macros Manual Entry Sheet

struct QuickMacrosSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let dayKey: String
    let mealSlot: MealSlot
    let settings: AppSettings
    let onLogged: (String) -> Void

    @State private var name = ""
    @State private var servingDescription = "1 serving"
    @State private var calories: Double = 0
    @State private var protein: Double = 0
    @State private var carbs: Double = 0
    @State private var fat: Double = 0
    @State private var saveAsPreset = false

    private var computedFromMacros: Double {
        (protein * 4.0) + (carbs * 4.0) + (fat * 9.0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Food") {
                    TextField("Meal or Food Name", text: $name)
                    TextField("Serving (e.g. 1 bowl, 200g)", text: $servingDescription)
                }

                Section("Macros") {
                    LabeledNumberField(label: "Calories (kcal)", value: $calories)
                    LabeledNumberField(label: "Protein (g)", value: $protein)
                    LabeledNumberField(label: "Carbs (g)", value: $carbs)
                    LabeledNumberField(label: "Fat (g)", value: $fat)

                    if calories == 0 && computedFromMacros > 0 {
                        Button("Use \(Int(computedFromMacros.rounded())) kcal from macros (4P + 4C + 9F)") {
                            calories = computedFromMacros.rounded()
                        }
                        .font(.caption.weight(.semibold))
                    }
                }

                Section {
                    Toggle("Also Save as Preset", isOn: $saveAsPreset)
                }
            }
            .navigationTitle("Quick Macros")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Log") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalName = cleanName.isEmpty ? "Quick Macros" : cleanName
                        let finalCals = calories > 0 ? calories : computedFromMacros.rounded()
                        let entry = FoodEntry(
                            dayKey: dayKey,
                            mealSlot: mealSlot,
                            name: finalName,
                            source: .manual,
                            servingDescription: servingDescription.isEmpty ? "1 serving" : servingDescription,
                            calories: finalCals,
                            proteinGrams: protein,
                            carbsGrams: carbs,
                            fatGrams: fat
                        )
                        let clearedFast = FoodLogRepository.logEntry(entry, settings: settings, in: modelContext)
                        if saveAsPreset {
                            let preset = MealPreset(
                                name: finalName,
                                defaultMealSlot: mealSlot,
                                items: [
                                    MealPresetItem(
                                        sortOrder: 0,
                                        name: finalName,
                                        servingDescription: entry.servingDescription,
                                        calories: finalCals,
                                        proteinGrams: protein,
                                        carbsGrams: carbs,
                                        fatGrams: fat
                                    )
                                ]
                            )
                            modelContext.insert(preset)
                            try? modelContext.save()
                        }
                        onLogged(clearedFast ? "Fast Day cleared — logged \(finalName)" : "Logged \(finalName)")
                        dismiss()
                    }
                    .disabled(calories <= 0 && computedFromMacros <= 0)
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Create Preset Sheet

struct CreatePresetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let defaultSlot: MealSlot
    @State private var name = ""
    @State private var servingDescription = "1 serving"
    @State private var calories: Double = 0
    @State private var protein: Double = 0
    @State private var carbs: Double = 0
    @State private var fat: Double = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Preset Meal") {
                    TextField("Preset Name (e.g. Post-Workout Shake)", text: $name)
                    TextField("Serving Description", text: $servingDescription)
                }
                Section("Macros") {
                    LabeledNumberField(label: "Calories (kcal)", value: $calories)
                    LabeledNumberField(label: "Protein (g)", value: $protein)
                    LabeledNumberField(label: "Carbs (g)", value: $carbs)
                    LabeledNumberField(label: "Fat (g)", value: $fat)
                }
            }
            .navigationTitle("New Meal Preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let preset = MealPreset(
                            name: clean,
                            defaultMealSlot: defaultSlot,
                            items: [
                                MealPresetItem(
                                    sortOrder: 0,
                                    name: clean,
                                    servingDescription: servingDescription,
                                    calories: calories,
                                    proteinGrams: protein,
                                    carbsGrams: carbs,
                                    fatGrams: fat
                                )
                            ]
                        )
                        modelContext.insert(preset)
                        try? modelContext.save()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
