import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Transferable Wrapper for Zero-Banner PasteButton

public nonisolated struct PastedImageData: Transferable, Sendable {
    public let data: Data

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            PastedImageData(data: data)
        }
    }
}

// MARK: - Fitdays Body Composition Card

struct FitdaysBodyCompCard: View {
    @Environment(\.modelContext) private var modelContext

    let mergedDays: [MergedBodyDay]
    let weightUnit: WeightUnit
    let onOpenSettings: () -> Void

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isParsingOCR = false
    @State private var ocrError: String?
    @State private var pendingReview: FitdaysOCRResponse?
    @State private var showAllMetrics = false

    private var latest: MergedBodyDay? { mergedDays.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Body Composition")
                        .font(.headline)
                    if let latest {
                        Text("\(latest.source.rawValue) · \(WeekCalendarHelper.navTitle(for: latest.dayKey))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                HStack(spacing: 6) {
                    PasteButton(payloadType: PastedImageData.self) { items in
                        if let first = items.first {
                            Task { await parseFitdaysImage(first.data) }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)

                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("Import", systemImage: "photo.badge.plus")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }
            }

            if isParsingOCR {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Extracting 18 Fitdays metrics with Gemini...")
                        .font(.caption.weight(.medium))
                }
                .padding(.vertical, 8)
            }

            if let ocrError {
                HStack {
                    Text(ocrError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    if !KeychainHelper().hasGeminiAPIKey() {
                        Button("Settings", action: onOpenSettings)
                            .font(.caption.weight(.semibold))
                    }
                }
            }

            if let latest {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    metricTile("Body Fat", value: latest.bodyFatPercent.map { String(format: "%.1f%%", $0) } ?? "—")
                    metricTile("Lean Mass", value: latest.leanBodyMassKg.map { weightUnit.formatted($0) } ?? "—")
                    metricTile("Skeletal M.", value: latest.skeletalMusclePercent.map { String(format: "%.1f%%", $0) } ?? "—")
                    metricTile("Visceral Fat", value: latest.visceralFatIndex.map { String(format: "%.0f", $0) } ?? "—")
                    metricTile("BMR", value: latest.bmrKcal.map { "\($0) kcal" } ?? "—")
                    metricTile("Body Water", value: latest.bodyWaterPercent.map { String(format: "%.1f%%", $0) } ?? "—")
                }

                Button {
                    showAllMetrics = true
                } label: {
                    HStack {
                        Text("View All 18+ Metrics & History")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .padding(.top, 4)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            } else {
                Text("Core weight, body fat %, and lean mass sync automatically from Apple Health. Tap Import (or Copy & Delete a Fitdays screenshot then Paste) to OCR all 18 extended Fitdays metrics.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await parseFitdaysImage(data)
                }
                selectedPhotoItem = nil
            }
        }
        .sheet(item: Binding(
            get: { pendingReview.map { FitdaysReviewWrapper(response: $0) } },
            set: { if $0 == nil { pendingReview = nil } }
        )) { wrapper in
            FitdaysImportReviewSheet(
                response: wrapper.response,
                weightUnit: weightUnit,
                onSaved: { pendingReview = nil }
            )
        }
        .sheet(isPresented: $showAllMetrics) {
            FitdaysAllMetricsSheet(mergedDays: mergedDays, weightUnit: weightUnit)
        }
    }

    private func metricTile(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemGroupedBackground)))
    }

    private func parseFitdaysImage(_ rawData: Data) async {
        guard KeychainHelper().hasGeminiAPIKey() else {
            ocrError = "Add your Gemini API key in Settings to OCR Fitdays screenshots."
            return
        }
        isParsingOCR = true
        ocrError = nil
        defer { isParsingOCR = false }

        do {
            let tiles = try await ImagePreprocessor.prepare(rawData: rawData, profile: .fitdaysReport)
            let result = try await GeminiClient.shared.parseFitdaysReport(images: tiles)
            guard result.isFitdaysReport else {
                ocrError = "This image doesn't look like a Fitdays body composition report."
                return
            }
            pendingReview = result
        } catch {
            ocrError = error.localizedDescription
        }
    }
}

private struct FitdaysReviewWrapper: Identifiable {
    let id = UUID()
    let response: FitdaysOCRResponse
}

// MARK: - Editable Fitdays OCR Confirmation Sheet

struct FitdaysImportReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let response: FitdaysOCRResponse
    let weightUnit: WeightUnit
    let onSaved: () -> Void

    @State private var recordedDate: Date
    @State private var weightKgText: String
    @State private var bodyFatText: String
    @State private var leanMassKgText: String
    @State private var bmiText: String
    @State private var muscleRateText: String
    @State private var muscleMassKgText: String
    @State private var skeletalMuscleText: String
    @State private var subFatText: String
    @State private var visceralFatText: String
    @State private var bodyWaterText: String
    @State private var boneMassKgText: String
    @State private var proteinPctText: String
    @State private var proteinMassKgText: String
    @State private var fatMassKgText: String
    @State private var bmrText: String
    @State private var metabolicAgeText: String
    @State private var standardWeightKgText: String
    @State private var obesityText: String
    @State private var bodyScoreText: String
    @State private var bodyTypeText: String
    @State private var hrText: String
    @State private var heartIndexText: String

    init(response: FitdaysOCRResponse, weightUnit: WeightUnit, onSaved: @escaping () -> Void) {
        self.response = response
        self.weightUnit = weightUnit
        self.onSaved = onSaved

        let parsedDate = response.measuredAtISO8601.flatMap { DayKey.parseLocalISO8601($0) } ?? Date()
        _recordedDate = State(initialValue: parsedDate)

        func fmtMass(_ raw: Double?) -> String {
            guard let kg = response.massInKg(raw, fallbackUnit: weightUnit) else { return "" }
            return String(format: "%.2f", weightUnit.fromKilograms(kg))
        }
        func fmtNum(_ val: Double?) -> String { val.map { String(format: "%.1f", $0) } ?? "" }
        func fmtInt(_ val: Int?) -> String { val.map(String.init) ?? "" }

        _weightKgText = State(initialValue: fmtMass(response.weight))
        _bodyFatText = State(initialValue: fmtNum(response.bodyFatPercent))
        _leanMassKgText = State(initialValue: fmtMass(response.fatFreeBodyWeight))
        _bmiText = State(initialValue: fmtNum(response.bmi))
        _muscleRateText = State(initialValue: fmtNum(response.muscleRatePercent))
        _muscleMassKgText = State(initialValue: fmtMass(response.muscleMass))
        _skeletalMuscleText = State(initialValue: fmtNum(response.skeletalMusclePercent))
        _subFatText = State(initialValue: fmtNum(response.subcutaneousFatPercent))
        _visceralFatText = State(initialValue: fmtNum(response.visceralFat))
        _bodyWaterText = State(initialValue: fmtNum(response.bodyWaterPercent))
        _boneMassKgText = State(initialValue: fmtMass(response.boneMass))
        _proteinPctText = State(initialValue: fmtNum(response.proteinPercent))
        _proteinMassKgText = State(initialValue: fmtMass(response.proteinMass))
        _fatMassKgText = State(initialValue: fmtMass(response.fatMass))
        _bmrText = State(initialValue: fmtInt(response.bmrKcal))
        _metabolicAgeText = State(initialValue: fmtInt(response.metabolicAge))
        _standardWeightKgText = State(initialValue: fmtMass(response.standardWeight))
        _obesityText = State(initialValue: fmtNum(response.obesityDegreePercent))
        _bodyScoreText = State(initialValue: fmtNum(response.bodyScore))
        _bodyTypeText = State(initialValue: response.bodyType ?? "")
        _hrText = State(initialValue: fmtInt(response.heartRateBpm))
        _heartIndexText = State(initialValue: fmtNum(response.heartIndex))
    }

    var body: some View {
        NavigationStack {
            Form {
                if !response.warnings.isEmpty {
                    Section("OCR Notes") {
                        ForEach(response.warnings, id: \.self) { w in
                            Text(w).font(.caption).foregroundStyle(.orange)
                        }
                    }
                }

                Section("Measurement Timestamp") {
                    DatePicker("Recorded", selection: $recordedDate)
                }

                Section("Core Metrics (\(weightUnit.unitLabel) / %)") {
                    editableRow("Weight (\(weightUnit.unitLabel))", text: $weightKgText)
                    editableRow("Body Fat (%)", text: $bodyFatText)
                    editableRow("Fat-Free / Lean Mass (\(weightUnit.unitLabel))", text: $leanMassKgText)
                    editableRow("BMI", text: $bmiText)
                    editableRow("Body Score", text: $bodyScoreText)
                    HStack {
                        Text("Body Type")
                        Spacer()
                        TextField("—", text: $bodyTypeText)
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section("Extended Fitdays Metrics") {
                    editableRow("Muscle Rate (%)", text: $muscleRateText)
                    editableRow("Muscle Mass (\(weightUnit.unitLabel))", text: $muscleMassKgText)
                    editableRow("Skeletal Muscle (%)", text: $skeletalMuscleText)
                    editableRow("Subcutaneous Fat (%)", text: $subFatText)
                    editableRow("Visceral Fat Index", text: $visceralFatText)
                    editableRow("Body Water (%)", text: $bodyWaterText)
                    editableRow("Bone Mass (\(weightUnit.unitLabel))", text: $boneMassKgText)
                    editableRow("Protein (%)", text: $proteinPctText)
                    editableRow("Protein Mass (\(weightUnit.unitLabel))", text: $proteinMassKgText)
                    editableRow("Fat Mass (\(weightUnit.unitLabel))", text: $fatMassKgText)
                    editableRow("BMR (kcal)", text: $bmrText)
                    editableRow("Metabolic Age (yrs)", text: $metabolicAgeText)
                    editableRow("Standard Weight (\(weightUnit.unitLabel))", text: $standardWeightKgText)
                    editableRow("Obesity Degree (%)", text: $obesityText)
                    editableRow("Heart Rate (bpm)", text: $hrText)
                    editableRow("Heart Index", text: $heartIndexText)
                }
            }
            .navigationTitle("Confirm Fitdays Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Snapshot") {
                        saveReport()
                        onSaved()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func editableRow(_ label: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("—", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 90)
        }
    }

    private func saveReport() {
        func parseDouble(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces)) }
        func parseMassKg(_ s: String) -> Double? { parseDouble(s).map { weightUnit.toKilograms($0) } }
        func parseInt(_ s: String) -> Int? { Int(s.trimmingCharacters(in: .whitespaces)) }

        let dayKey = DayKey.from(recordedDate)
        let report = FitdaysOCRReport(
            dayKey: dayKey,
            recordedAt: recordedDate,
            weightKg: parseMassKg(weightKgText),
            bodyFatPercent: parseDouble(bodyFatText),
            leanBodyMassKg: parseMassKg(leanMassKgText),
            bmi: parseDouble(bmiText),
            muscleRatePercent: parseDouble(muscleRateText),
            muscleMassKg: parseMassKg(muscleMassKgText),
            skeletalMusclePercent: parseDouble(skeletalMuscleText),
            subcutaneousFatPercent: parseDouble(subFatText),
            visceralFatIndex: parseDouble(visceralFatText),
            bodyWaterPercent: parseDouble(bodyWaterText),
            boneMassKg: parseMassKg(boneMassKgText),
            proteinPercent: parseDouble(proteinPctText),
            proteinMassKg: parseMassKg(proteinMassKgText),
            fatMassKg: parseMassKg(fatMassKgText),
            bmrKcal: parseInt(bmrText),
            metabolicAgeYears: parseInt(metabolicAgeText),
            standardWeightKg: parseMassKg(standardWeightKgText),
            obesityDegreePercent: parseDouble(obesityText),
            bodyScore: parseDouble(bodyScoreText),
            bodyType: bodyTypeText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : bodyTypeText,
            heartRateBpm: parseInt(hrText),
            heartIndex: parseDouble(heartIndexText)
        )
        modelContext.insert(report)
        try? modelContext.save()
    }
}

// MARK: - Full 18+ Metrics Detail & History Sheet

private struct FitdaysAllMetricsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let mergedDays: [MergedBodyDay]
    let weightUnit: WeightUnit

    var body: some View {
        NavigationStack {
            List {
                if let latest = mergedDays.last {
                    Section("Latest Snapshot (\(WeekCalendarHelper.navTitle(for: latest.dayKey)) · \(latest.source.rawValue))") {
                        row("Weight", latest.weightKg.map { weightUnit.formatted($0) })
                        row("Body Fat", latest.bodyFatPercent.map { String(format: "%.1f%%", $0) })
                        row("Lean / Fat-Free Mass", latest.leanBodyMassKg.map { weightUnit.formatted($0) })
                        row("BMI", latest.bmi.map { String(format: "%.1f", $0) })
                        row("Muscle Rate", latest.muscleRatePercent.map { String(format: "%.1f%%", $0) })
                        row("Muscle Mass", latest.muscleMassKg.map { weightUnit.formatted($0) })
                        row("Skeletal Muscle", latest.skeletalMusclePercent.map { String(format: "%.1f%%", $0) })
                        row("Subcutaneous Fat", latest.subcutaneousFatPercent.map { String(format: "%.1f%%", $0) })
                        row("Visceral Fat Index", latest.visceralFatIndex.map { String(format: "%.0f", $0) })
                        row("Body Water", latest.bodyWaterPercent.map { String(format: "%.1f%%", $0) })
                        row("Bone Mass", latest.boneMassKg.map { weightUnit.formatted($0) })
                        row("Protein %", latest.proteinPercent.map { String(format: "%.1f%%", $0) })
                        row("Protein Mass", latest.proteinMassKg.map { weightUnit.formatted($0) })
                        row("Fat Mass", latest.fatMassKg.map { weightUnit.formatted($0) })
                        row("BMR", latest.bmrKcal.map { "\($0) kcal" })
                        row("Metabolic Age", latest.metabolicAgeYears.map { "\($0) yrs" })
                        row("Standard Weight", latest.standardWeightKg.map { weightUnit.formatted($0) })
                        row("Obesity Degree", latest.obesityDegreePercent.map { String(format: "%.1f%%", $0) })
                        row("Body Score", latest.bodyScore.map { String(format: "%.1f / 100", $0) })
                        row("Body Type", latest.bodyType)
                        row("Heart Rate", latest.heartRateBpm.map { "\($0) bpm" })
                        row("Heart Index", latest.heartIndex.map { String(format: "%.1f L/min/m²", $0) })
                    }
                }

                Section("History (\(mergedDays.count) days)") {
                    ForEach(mergedDays.reversed()) { day in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(WeekCalendarHelper.navTitle(for: day.dayKey)).font(.subheadline.weight(.medium))
                                Text(day.source.rawValue).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                if let kg = day.weightKg {
                                    Text(weightUnit.formatted(kg)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                                if let bf = day.bodyFatPercent {
                                    Text(String(format: "%.1f%% BF", bf)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Body Composition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value {
            LabeledContent(label, value: value)
        }
    }
}
