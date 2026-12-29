import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct AILoggerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let dayKey: String
    let mealSlot: MealSlot
    let settings: AppSettings
    let onOpenSettings: () -> Void
    let onLogged: (String) -> Void

    @State private var descriptionText: String = ""
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var rawPhotoData: Data?
    @State private var preparedPhoto: PreparedImage?
    @State private var showCamera = false

    @State private var isEstimating = false
    @State private var errorMessage: String?
    @State private var estimate: FoodEstimationResponse?

    // Editable card fields synced from estimate
    @State private var editedMealName: String = ""
    @State private var editedCalories: Double = 0
    @State private var editedProtein: Double = 0
    @State private var editedCarbs: Double = 0
    @State private var editedFat: Double = 0
    @State private var saveAsPreset: Bool = false
    @State private var showRefineSheet: Bool = false

    private var hasAPIKey: Bool { KeychainHelper().hasGeminiAPIKey() }
    private var canEstimate: Bool {
        !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rawPhotoData != nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if !hasAPIKey {
                        missingKeyCard
                    } else {
                        inputCard

                        if isEstimating {
                            estimatingSkeletonCard
                        } else if let errorMessage {
                            errorBanner(errorMessage)
                        } else if let estimate {
                            bestGuessMacroCard(estimate)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("AI Meal Logger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraImagePicker { data in
                    if let data {
                        rawPhotoData = data
                        estimate = nil
                    }
                }
            }
            .sheet(isPresented: $showRefineSheet) {
                if let current = currentWorkingEstimate {
                    AIRefineChatSheet(
                        initialEstimate: current,
                        optionalImage: preparedPhoto,
                        mealSlot: mealSlot,
                        onApplyAndLog: { updated in
                            applyEstimate(updated)
                            logCurrentMeal()
                        },
                        onApplyOnly: { updated in
                            applyEstimate(updated)
                        }
                    )
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        rawPhotoData = data
                        estimate = nil
                    }
                    selectedPhotoItem = nil
                }
            }
        }
    }

    private var currentWorkingEstimate: FoodEstimationResponse? {
        guard let estimate else { return nil }
        return FoodEstimationResponse(
            mealName: editedMealName.isEmpty ? estimate.mealName : editedMealName,
            items: estimate.items,
            totalCalories: Int(editedCalories.rounded()),
            totalProteinGrams: editedProtein,
            totalCarbsGrams: editedCarbs,
            totalFatGrams: editedFat,
            confidence: estimate.confidence,
            assumptions: estimate.assumptions,
            clarifyingHint: estimate.clarifyingHint
        )
    }

    // MARK: - Subviews

    private var missingKeyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "key.fill")
                .font(.largeTitle)
                .foregroundStyle(.purple)
            Text("Add Your Gemini API Key")
                .font(.headline)
            Text("Fuel & Forge calls gemini-3.5-flash-lite directly from your iPhone using your personal API key stored securely in iOS Keychain. Photos are never stored on Google servers.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Configure in Settings") {
                dismiss()
                onOpenSettings()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        showCamera = true
                    } label: {
                        Label("Take Photo", systemImage: "camera")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Label(rawPhotoData == nil ? "Photo Library" : "Change Photo", systemImage: "photo")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if let data = rawPhotoData, let uiImg = UIImage(data: data) {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        rawPhotoData = nil
                        preparedPhoto = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.65))
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                TextField(
                    "Describe meal or use iOS keyboard dictation (e.g. 6oz grilled chicken, 1 cup rice, tbsp olive oil)...",
                    text: $descriptionText,
                    axis: .vertical
                )
                .lineLimit(2...5)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemGroupedBackground)))

                Text("Tip: Tap the microphone icon on your iOS keyboard for hands-free voice dictation.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await runEstimation() }
            } label: {
                Label(estimate == nil ? "Estimate Macros" : "Re-Estimate", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canEstimate || isEstimating)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var estimatingSkeletonCard: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Analyzing meal with gemini-3.5-flash-lite...")
                .font(.subheadline.weight(.medium))
            Text("EXIF & GPS metadata stripped locally before upload · store: false")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func errorBanner(_ message: String) -> some View {
        VStack(spacing: 10) {
            Label("Estimation Failed", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Retry") {
                Task { await runEstimation() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.orange.opacity(0.10)))
    }

    private func bestGuessMacroCard(_ est: FoodEstimationResponse) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Meal Name", text: $editedMealName)
                    .font(.headline)
                confidenceBadge(est.confidence)
            }

            // Direct Editable Macro Totals
            HStack(spacing: 8) {
                macroTile("Calories", unit: "kcal", value: $editedCalories, color: .orange)
                macroTile("Protein", unit: "g", value: $editedProtein, color: .blue)
                macroTile("Carbs", unit: "g", value: $editedCarbs, color: .teal)
                macroTile("Fat", unit: "g", value: $editedFat, color: .purple)
            }

            if !est.items.isEmpty {
                DisclosureGroup("Itemized Breakdown (\(est.items.count) items)") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(est.items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name).font(.caption.weight(.medium))
                                    Text(item.portionDescription).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(item.calories) kcal · \(Int(item.proteinGrams.rounded()))P/\(Int(item.carbsGrams.rounded()))C/\(Int(item.fatGrams.rounded()))F")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.caption.weight(.semibold))
            }

            if !est.assumptions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Assumptions")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(est.assumptions.joined(separator: " • "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Also save as Preset", isOn: $saveAsPreset)
                .font(.caption)

            VStack(spacing: 8) {
                Button {
                    logCurrentMeal()
                } label: {
                    Text("Log to \(mealSlot.displayName)")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showRefineSheet = true
                } label: {
                    Label("Refine in Chat", systemImage: "bubble.left.and.bubble.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func macroTile(_ title: String, unit: String, value: Binding<Double>, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(color)
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .monospacedDigit()
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.12)))
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func confidenceBadge(_ confidence: AIConfidence) -> some View {
        let color: Color = (confidence == .high) ? .green : (confidence == .medium ? .orange : .secondary)
        return Text(confidence.rawValue.capitalized)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }

    // MARK: - Actions

    private func runEstimation() async {
        isEstimating = true
        errorMessage = nil
        defer { isEstimating = false }

        do {
            var prepared: [PreparedImage] = []
            if let raw = rawPhotoData {
                prepared = try await ImagePreprocessor.prepare(rawData: raw, profile: .foodPhoto)
                preparedPhoto = prepared.first
            }
            let result = try await GeminiClient.shared.estimateMeal(
                userText: descriptionText,
                images: prepared
            )
            applyEstimate(result)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyEstimate(_ result: FoodEstimationResponse) {
        estimate = result
        editedMealName = result.mealName
        editedCalories = Double(result.totalCalories)
        editedProtein = result.totalProteinGrams
        editedCarbs = result.totalCarbsGrams
        editedFat = result.totalFatGrams
    }

    private func logCurrentMeal() {
        let finalName = editedMealName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "AI Logged Meal"
            : editedMealName.trimmingCharacters(in: .whitespacesAndNewlines)
        let source: FoodEntrySource = (rawPhotoData != nil) ? .aiPhoto : .aiText
        let assumptionsStr = estimate?.assumptions.isEmpty == false
            ? estimate?.assumptions.joined(separator: " • ")
            : nil

        let entry = FoodEntry(
            dayKey: dayKey,
            mealSlot: mealSlot,
            name: finalName,
            source: source,
            servingDescription: "1 meal",
            calories: editedCalories,
            proteinGrams: editedProtein,
            carbsGrams: editedCarbs,
            fatGrams: editedFat,
            aiAssumptions: assumptionsStr,
            aiConfidence: estimate?.confidence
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
                        servingDescription: "1 meal",
                        calories: editedCalories,
                        proteinGrams: editedProtein,
                        carbsGrams: editedCarbs,
                        fatGrams: editedFat
                    )
                ]
            )
            modelContext.insert(preset)
            try? modelContext.save()
        }

        onLogged(clearedFast ? "Fast Day cleared — logged \(finalName)" : "Logged \(finalName)")
        dismiss()
    }
}

// MARK: - Shared Camera UIImagePickerController Representable

struct CameraImagePicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let onPicked: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraImagePicker
        init(parent: CameraImagePicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let img = info[.originalImage] as? UIImage
            let data = img?.jpegData(compressionQuality: 0.9)
            parent.onPicked(data)
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onPicked(nil)
            parent.dismiss()
        }
    }
}
