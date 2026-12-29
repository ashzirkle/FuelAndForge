import SwiftData
import SwiftUI

struct MealSlotHeaderRow: View {
    let slot: MealSlot
    let entries: [FoodEntry]
    let hasYesterdayEntries: Bool
    let onAddTapped: () -> Void
    let onCopyYesterdaySlot: () -> Void
    let onSaveAsPreset: () -> Void
    let onClearSlot: () -> Void

    private var slotCalories: Int { Int(entries.reduce(0.0) { $0 + $1.calories }.rounded()) }
    private var slotProtein: Int { Int(entries.reduce(0.0) { $0 + $1.proteinGrams }.rounded()) }
    private var slotCarbs: Int { Int(entries.reduce(0.0) { $0 + $1.carbsGrams }.rounded()) }
    private var slotFat: Int { Int(entries.reduce(0.0) { $0 + $1.fatGrams }.rounded()) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: slot.symbolName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(slotTint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(slot.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if !entries.isEmpty {
                    Text("\(slotProtein)P · \(slotCarbs)C · \(slotFat)F")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Spacer()

            if entries.isEmpty {
                if hasYesterdayEntries {
                    Button(action: onCopyYesterdaySlot) {
                        Text("Copy Yesterday")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color(.tertiarySystemFill)))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("\(slotCalories) kcal")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()

                Menu {
                    if hasYesterdayEntries {
                        Button("Copy from Yesterday", systemImage: "doc.on.doc", action: onCopyYesterdaySlot)
                    }
                    Button("Save Slot as Preset", systemImage: "bookmark", action: onSaveAsPreset)
                    Divider()
                    Button("Clear \(slot.displayName)", systemImage: "trash", role: .destructive, action: onClearSlot)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                }
            }

            Button(action: onAddTapped) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add food to \(slot.displayName)")
        }
        .padding(.vertical, 2)
    }

    private var slotTint: Color {
        switch slot {
        case .postWorkout: return .orange
        case .breakfast: return .yellow
        case .lunch: return .teal
        case .dinner: return .indigo
        case .snacks: return .green
        }
    }
}

struct FoodEntryRowView: View {
    let entry: FoodEntry

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(entry.servingDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if entry.source == .aiPhoto || entry.source == .aiText {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if entry.source == .barcode || entry.source == .aiLabel {
                        Image(systemName: "barcode")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Int(entry.calories.rounded()))")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text("\(Int(entry.proteinGrams.rounded()))P · \(Int(entry.carbsGrams.rounded()))C · \(Int(entry.fatGrams.rounded()))F")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Edit Food Entry Sheet

struct EditFoodEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let entry: FoodEntry
    let onDelete: () -> Void

    @State private var name: String
    @State private var servingDescription: String
    @State private var mealSlot: MealSlot
    @State private var multiplier: Double = 1.0
    @State private var calories: Double
    @State private var protein: Double
    @State private var carbs: Double
    @State private var fat: Double
    @State private var baseCalories: Double
    @State private var baseProtein: Double
    @State private var baseCarbs: Double
    @State private var baseFat: Double
    @State private var savedPresetConfirmation = false

    init(entry: FoodEntry, onDelete: @escaping () -> Void) {
        self.entry = entry
        self.onDelete = onDelete
        _name = State(initialValue: entry.name)
        _servingDescription = State(initialValue: entry.servingDescription)
        _mealSlot = State(initialValue: entry.mealSlot)
        _calories = State(initialValue: entry.calories)
        _protein = State(initialValue: entry.proteinGrams)
        _carbs = State(initialValue: entry.carbsGrams)
        _fat = State(initialValue: entry.fatGrams)
        _baseCalories = State(initialValue: entry.calories)
        _baseProtein = State(initialValue: entry.proteinGrams)
        _baseCarbs = State(initialValue: entry.carbsGrams)
        _baseFat = State(initialValue: entry.fatGrams)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Food Details") {
                    TextField("Food Name", text: $name)
                    TextField("Serving Description", text: $servingDescription)
                    Picker("Meal Slot", selection: $mealSlot) {
                        ForEach(MealSlot.allCases) { slot in
                            Text(slot.displayName).tag(slot)
                        }
                    }
                }

                Section("Quick Portion Scale") {
                    HStack(spacing: 8) {
                        ForEach([0.5, 0.75, 1.0, 1.5, 2.0], id: \.self) { scale in
                            Button {
                                applyScale(scale)
                            } label: {
                                Text("\(formatScale(scale))×")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(abs(multiplier - scale) < 0.01 ? Color.accentColor : Color(.tertiarySystemFill))
                                    )
                                    .foregroundStyle(abs(multiplier - scale) < 0.01 ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("Macros (Calories, P / C / F)") {
                    LabeledNumberField(label: "Calories (kcal)", value: $calories)
                    LabeledNumberField(label: "Protein (g)", value: $protein)
                    LabeledNumberField(label: "Carbs (g)", value: $carbs)
                    LabeledNumberField(label: "Fat (g)", value: $fat)
                }

                if let assumptions = entry.aiAssumptions, !assumptions.isEmpty {
                    Section("AI Assumptions") {
                        Text(assumptions)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        let preset = MealPreset(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            defaultMealSlot: mealSlot,
                            items: [
                                MealPresetItem(
                                    sortOrder: 0,
                                    name: name,
                                    brand: entry.brand,
                                    barcode: entry.barcode,
                                    servingDescription: servingDescription,
                                    servings: entry.servings * multiplier,
                                    calories: calories,
                                    proteinGrams: protein,
                                    carbsGrams: carbs,
                                    fatGrams: fat
                                )
                            ]
                        )
                        modelContext.insert(preset)
                        try? modelContext.save()
                        savedPresetConfirmation = true
                    } label: {
                        Label(savedPresetConfirmation ? "Saved as Preset" : "Save as Reusable Preset", systemImage: savedPresetConfirmation ? "checkmark.circle.fill" : "bookmark")
                    }
                    .disabled(savedPresetConfirmation)

                    Button("Delete Entry", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Edit Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        entry.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        entry.normalizedName = DayKey.normalizeName(entry.name)
                        entry.servingDescription = servingDescription
                        entry.mealSlot = mealSlot
                        entry.servings = max(0.01, entry.servings * multiplier)
                        entry.calories = max(0, calories)
                        entry.proteinGrams = max(0, protein)
                        entry.carbsGrams = max(0, carbs)
                        entry.fatGrams = max(0, fat)
                        entry.updatedAt = Date()
                        try? modelContext.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func applyScale(_ scale: Double) {
        multiplier = scale
        calories = (baseCalories * scale).rounded()
        protein = ((baseProtein * scale) * 10).rounded() / 10
        carbs = ((baseCarbs * scale) * 10).rounded() / 10
        fat = ((baseFat * scale) * 10).rounded() / 10
    }

    private func formatScale(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(format: "%.2g", value)
    }
}

struct LabeledNumberField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", value: $value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 90)
        }
    }
}
