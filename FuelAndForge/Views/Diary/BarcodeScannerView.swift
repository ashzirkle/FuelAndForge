import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import Vision
import VisionKit

struct BarcodeScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let dayKey: String
    let mealSlot: MealSlot
    let settings: AppSettings
    let onOpenSettings: () -> Void
    let onLogged: (String) -> Void

    enum ScanPhase {
        case scanning
        case loading(barcode: String)
        case productReady(ProductReviewModel)
        case notFound(barcode: String, reason: String)
        case parsingLabel
        case labelReady(NutritionLabelReviewModel)
        case error(String)
    }

    struct ProductReviewModel {
        let canonicalBarcode: String
        var name: String
        var brand: String?
        var servingDescription: String
        var servingWeightGrams: Double?
        var perServing: MacroSnapshot?
        var per100g: MacroSnapshot?
        var useGramsMode: Bool
        var servingsCount: Double
        var gramsAmount: Double
        var qualityFlags: [NutritionQualityFlag]
        var fromLocalCache: Bool
    }

    struct NutritionLabelReviewModel {
        let pendingBarcode: String?
        var name: String
        var brand: String
        var servingDescription: String
        var servingWeightGrams: Double?
        var calories: Double
        var protein: Double
        var carbs: Double
        var fat: Double
        var per100g: LabelMacroBlock?
        var warnings: [String]
        var rememberForBarcode: Bool
        var saveAsPreset: Bool
    }

    @State private var phase: ScanPhase = .scanning
    @State private var isScannerActive = true
    @State private var manualBarcodeText = ""
    @State private var cameraAuthStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var showLabelCamera = false
    @State private var selectedLabelPhoto: PhotosPickerItem?
    @State private var pendingBarcodeForLabel: String?

    private var scannerSupported: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if scannerSupported && cameraAuthStatus == .authorized {
                    BarcodeDataScannerRepresentable(isScanning: $isScannerActive) { rawCode, symbology in
                        handleScannedBarcode(rawCode, symbology: symbology)
                    }
                    .ignoresSafeArea()
                } else {
                    scannerUnavailableFallback
                }

                // Bottom Overlay Sheet / Controls
                VStack {
                    Spacer()
                    overlayContent
                        .padding(16)
                }
            }
            .navigationTitle("Scan Barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                if cameraAuthStatus == .notDetermined {
                    let granted = await AVCaptureDevice.requestAccess(for: .video)
                    cameraAuthStatus = granted ? .authorized : .denied
                }
            }
            .sheet(isPresented: $showLabelCamera) {
                CameraImagePicker { imageData in
                    if let imageData {
                        Task { await runLabelOCR(rawData: imageData) }
                    }
                }
            }
            .onChange(of: selectedLabelPhoto) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await runLabelOCR(rawData: data)
                    }
                    selectedLabelPhoto = nil
                }
            }
        }
    }

    // MARK: - Fallback when Camera Denied or Simulator Unsupported (R-14)

    private var scannerUnavailableFallback: some View {
        VStack(spacing: 16) {
            Image(systemName: cameraAuthStatus == .denied ? "camera.fill" : "barcode.viewfinder")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(cameraAuthStatus == .denied ? "Camera Access Needed" : "Live Scanner Unavailable Here")
                .font(.headline)
            Text(cameraAuthStatus == .denied
                 ? "Enable Camera access in iOS Settings to scan barcodes, or enter a barcode manually below."
                 : "Type a UPC/EAN barcode below or snap/pick a Nutrition Facts label.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if cameraAuthStatus == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { UIApplication.shared.open(url) }
                    .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 8) {
                TextField("Type UPC / EAN barcode...", text: $manualBarcodeText)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                Button("Lookup") {
                    handleScannedBarcode(manualBarcodeText, symbology: .manual)
                }
                .buttonStyle(.borderedProminent)
                .disabled(manualBarcodeText.trimmingCharacters(in: .whitespaces).count < 6)
            }
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Overlay States

    @ViewBuilder
    private var overlayContent: some View {
        switch phase {
        case .scanning:
            VStack(spacing: 10) {
                Text("Point camera at a food barcode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            pendingBarcodeForLabel = nil
                            isScannerActive = false
                            showLabelCamera = true
                        } label: {
                            Label("Snap Nutrition Label", systemImage: "doc.text.viewfinder")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    PhotosPicker(selection: $selectedLabelPhoto, matching: .images) {
                        Label("Pick Label Photo", systemImage: "photo")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

        case .loading(let code):
            HStack(spacing: 12) {
                ProgressView()
                Text("Looking up \(code)...")
                    .font(.subheadline.weight(.medium))
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

        case .parsingLabel:
            HStack(spacing: 12) {
                ProgressView()
                Text("Reading Nutrition Facts with Gemini...")
                    .font(.subheadline.weight(.medium))
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

        case .notFound(let barcode, let reason):
            VStack(alignment: .leading, spacing: 10) {
                Text("Not Found (\(barcode))")
                    .font(.headline)
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            pendingBarcodeForLabel = barcode
                            showLabelCamera = true
                        } label: {
                            Label("Snap Nutrition Label", systemImage: "camera.viewfinder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    PhotosPicker(selection: $selectedLabelPhoto, matching: .images) {
                        Label("Pick Label", systemImage: "photo")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                Button("Scan Again") {
                    phase = .scanning
                    isScannerActive = true
                }
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

        case .productReady(let model):
            ProductReviewCard(
                model: model,
                mealSlot: mealSlot,
                onSnapLabelInstead: {
                    pendingBarcodeForLabel = model.canonicalBarcode
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        showLabelCamera = true
                    }
                },
                onScanAgain: {
                    phase = .scanning
                    isScannerActive = true
                },
                onLog: { reviewed in
                    logReviewedProduct(reviewed)
                }
            )

        case .labelReady(let labelModel):
            NutritionLabelReviewCard(
                model: labelModel,
                mealSlot: mealSlot,
                onCancel: {
                    phase = .scanning
                    isScannerActive = true
                },
                onSave: { confirmed in
                    logConfirmedLabel(confirmed)
                }
            )

        case .error(let msg):
            VStack(spacing: 10) {
                Text(msg)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    if !KeychainHelper().hasGeminiAPIKey() {
                        Button("Open Settings", action: onOpenSettings)
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Scan Again") {
                        phase = .scanning
                        isScannerActive = true
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    // MARK: - Barcode Lookup Pipeline (Local Cache First -> OFF v2)

    private func handleScannedBarcode(_ rawCode: String, symbology: BarcodeSymbology) {
        guard let normalized = BarcodeNormalizer.normalize(rawCode, symbology: symbology) else {
            return
        }
        // R-14: Stop scanning immediately on first valid read to prevent duplicate network calls
        isScannerActive = false

        // 1. Check dedicated local CachedBarcodeFood first (< 50 ms, 100% offline!)
        if let cached = BarcodeCacheRepository.lookup(canonicalBarcode: normalized.canonical, in: modelContext) {
            let perServing = MacroSnapshot(
                calories: cached.perServingCalories,
                proteinGrams: cached.perServingProteinGrams,
                carbsGrams: cached.perServingCarbsGrams,
                fatGrams: cached.perServingFatGrams
            )
            let per100g = MacroSnapshot(
                calories: cached.per100gCalories,
                proteinGrams: cached.per100gProteinGrams,
                carbsGrams: cached.per100gCarbsGrams,
                fatGrams: cached.per100gFatGrams
            )
            let useGrams = !perServing.isComplete && per100g.isComplete
            phase = .productReady(ProductReviewModel(
                canonicalBarcode: cached.canonicalBarcode,
                name: cached.name,
                brand: cached.brand,
                servingDescription: cached.servingDescription,
                servingWeightGrams: cached.servingWeightGrams,
                perServing: perServing.hasAnyValue ? perServing : nil,
                per100g: per100g.hasAnyValue ? per100g : nil,
                useGramsMode: useGrams,
                servingsCount: 1.0,
                gramsAmount: cached.servingWeightGrams ?? 100.0,
                qualityFlags: [],
                fromLocalCache: true
            ))
            return
        }

        // 2. Query Open Food Facts API v2
        phase = .loading(barcode: normalized.canonical)
        Task {
            let outcome = await OpenFoodFactsClient.shared.lookup(rawCode: rawCode, symbology: symbology)
            switch outcome {
            case .found(let product):
                phase = .productReady(makeReviewModel(from: product))
            case .incomplete(let product):
                if product.perServing?.hasAnyValue == true || product.per100g?.hasAnyValue == true {
                    phase = .productReady(makeReviewModel(from: product))
                } else {
                    phase = .notFound(barcode: product.canonicalBarcode, reason: "Product found on Open Food Facts, but macros are missing. Snap the Nutrition Facts label instead.")
                }
            case .notFound(let code):
                phase = .notFound(barcode: code, reason: "Not in Open Food Facts. Snap the Nutrition Facts label to parse & cache it locally.")
            case .offline:
                phase = .notFound(barcode: normalized.canonical, reason: "You're offline and this barcode isn't cached yet.")
            case .rateLimited:
                phase = .notFound(barcode: normalized.canonical, reason: "Open Food Facts rate limit reached. Snap the Nutrition Facts label instead.")
            case .serviceUnavailable:
                phase = .notFound(barcode: normalized.canonical, reason: "Open Food Facts is temporarily unavailable. Snap the Nutrition Facts label instead.")
            case .invalidBarcode:
                phase = .scanning
                isScannerActive = true
            }
        }
    }

    private func makeReviewModel(from product: NormalizedOFFProduct) -> ProductReviewModel {
        let useGrams: Bool
        let defaultGrams: Double
        switch product.defaultMode {
        case .servings:
            useGrams = false
            defaultGrams = product.servingQuantityGrams ?? 100.0
        case .grams(let amt):
            useGrams = true
            defaultGrams = amt
        }
        return ProductReviewModel(
            canonicalBarcode: product.canonicalBarcode,
            name: product.displayName,
            brand: product.brand,
            servingDescription: product.servingDescription ?? (useGrams ? "100 g" : "1 serving"),
            servingWeightGrams: product.servingQuantityGrams,
            perServing: product.perServing,
            per100g: product.per100g,
            useGramsMode: useGrams,
            servingsCount: 1.0,
            gramsAmount: defaultGrams,
            qualityFlags: product.qualityFlags,
            fromLocalCache: false
        )
    }

    private func runLabelOCR(rawData: Data) async {
        guard KeychainHelper().hasGeminiAPIKey() else {
            phase = .error("Add your Gemini API key in Settings to scan Nutrition Facts labels.")
            return
        }
        phase = .parsingLabel
        do {
            let images = try await ImagePreprocessor.prepare(rawData: rawData, profile: .nutritionLabel)
            let result = try await GeminiClient.shared.parseNutritionLabel(images: images)
            guard result.isNutritionLabel else {
                phase = .error("Couldn't find a readable Nutrition Facts label in that photo. Try a closer, well-lit shot.")
                return
            }
            let base = result.perServing.calories != nil ? result.perServing : (result.per100g ?? result.perServing)
            phase = .labelReady(NutritionLabelReviewModel(
                pendingBarcode: pendingBarcodeForLabel,
                name: result.productName ?? "Scanned Packaged Food",
                brand: result.brand ?? "",
                servingDescription: result.servingSizeDescription ?? (result.perServing.calories != nil ? "1 serving" : "100 g"),
                servingWeightGrams: result.servingWeightGrams,
                calories: Double(base.calories ?? 0),
                protein: base.proteinGrams ?? 0,
                carbs: base.carbsGrams ?? 0,
                fat: base.fatGrams ?? 0,
                per100g: result.per100g,
                warnings: result.warnings,
                rememberForBarcode: pendingBarcodeForLabel != nil,
                saveAsPreset: false
            ))
        } catch {
            phase = .error(error.localizedDescription)
        }
    }

    private func logReviewedProduct(_ reviewed: ProductReviewModel) {
        let totals: (kcal: Double, p: Double, c: Double, f: Double, desc: String, qty: Double)
        if reviewed.useGramsMode, let base = reviewed.per100g {
            let factor = reviewed.gramsAmount / 100.0
            totals = (
                ((base.calories ?? 0) * factor).rounded(),
                ((base.proteinGrams ?? 0) * factor * 10).rounded() / 10,
                ((base.carbsGrams ?? 0) * factor * 10).rounded() / 10,
                ((base.fatGrams ?? 0) * factor * 10).rounded() / 10,
                "\(Int(reviewed.gramsAmount.rounded())) g",
                factor
            )
        } else {
            let base = reviewed.perServing ?? reviewed.per100g ?? MacroSnapshot(calories: 0, proteinGrams: 0, carbsGrams: 0, fatGrams: 0)
            let s = reviewed.servingsCount
            totals = (
                ((base.calories ?? 0) * s).rounded(),
                ((base.proteinGrams ?? 0) * s * 10).rounded() / 10,
                ((base.carbsGrams ?? 0) * s * 10).rounded() / 10,
                ((base.fatGrams ?? 0) * s * 10).rounded() / 10,
                s == 1.0 ? reviewed.servingDescription : "\(String(format: "%.2g", s))× \(reviewed.servingDescription)",
                s
            )
        }

        // Persist into dedicated CachedBarcodeFood so future scans are instant & offline
        BarcodeCacheRepository.upsert(
            canonicalBarcode: reviewed.canonicalBarcode,
            name: reviewed.name,
            brand: reviewed.brand,
            source: .barcode,
            servingDescription: reviewed.servingDescription,
            servingWeightGrams: reviewed.servingWeightGrams,
            perServing: (
                reviewed.perServing?.calories,
                reviewed.perServing?.proteinGrams,
                reviewed.perServing?.carbsGrams,
                reviewed.perServing?.fatGrams
            ),
            per100g: (
                reviewed.per100g?.calories,
                reviewed.per100g?.proteinGrams,
                reviewed.per100g?.carbsGrams,
                reviewed.per100g?.fatGrams
            ),
            in: modelContext
        )

        let entry = FoodEntry(
            dayKey: dayKey,
            mealSlot: mealSlot,
            name: reviewed.name,
            brand: reviewed.brand,
            source: .barcode,
            barcode: reviewed.canonicalBarcode,
            servingDescription: totals.desc,
            servings: totals.qty,
            calories: totals.kcal,
            proteinGrams: totals.p,
            carbsGrams: totals.c,
            fatGrams: totals.f
        )
        let clearedFast = FoodLogRepository.logEntry(entry, settings: settings, in: modelContext)
        onLogged(clearedFast ? "Fast Day cleared — logged \(reviewed.name)" : "Logged \(reviewed.name)")
        dismiss()
    }

    private func logConfirmedLabel(_ confirmed: NutritionLabelReviewModel) {
        let cleanName = confirmed.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "Packaged Food" : cleanName
        let brandOrNil = confirmed.brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : confirmed.brand

        if confirmed.rememberForBarcode, let code = confirmed.pendingBarcode {
            BarcodeCacheRepository.upsert(
                canonicalBarcode: code,
                name: finalName,
                brand: brandOrNil,
                source: .aiLabel,
                servingDescription: confirmed.servingDescription,
                servingWeightGrams: confirmed.servingWeightGrams,
                perServing: (confirmed.calories, confirmed.protein, confirmed.carbs, confirmed.fat),
                per100g: (
                    confirmed.per100g?.calories.map(Double.init),
                    confirmed.per100g?.proteinGrams,
                    confirmed.per100g?.carbsGrams,
                    confirmed.per100g?.fatGrams
                ),
                in: modelContext
            )
            Task { await OpenFoodFactsClient.shared.invalidateCache(for: code) }
        }

        let entry = FoodEntry(
            dayKey: dayKey,
            mealSlot: mealSlot,
            name: finalName,
            brand: brandOrNil,
            source: .aiLabel, // XM-05: Strict aiLabel source
            barcode: confirmed.pendingBarcode,
            servingDescription: confirmed.servingDescription,
            calories: confirmed.calories,
            proteinGrams: confirmed.protein,
            carbsGrams: confirmed.carbs,
            fatGrams: confirmed.fat
        )
        let clearedFast = FoodLogRepository.logEntry(entry, settings: settings, in: modelContext)

        if confirmed.saveAsPreset {
            let preset = MealPreset(
                name: finalName,
                defaultMealSlot: mealSlot,
                items: [
                    MealPresetItem(
                        sortOrder: 0,
                        name: finalName,
                        brand: brandOrNil,
                        barcode: confirmed.pendingBarcode,
                        servingDescription: confirmed.servingDescription,
                        calories: confirmed.calories,
                        proteinGrams: confirmed.protein,
                        carbsGrams: confirmed.carbs,
                        fatGrams: confirmed.fat
                    )
                ]
            )
            modelContext.insert(preset)
            try? modelContext.save()
        }

        onLogged(clearedFast ? "Fast Day cleared — logged \(finalName)" : "Logged \(finalName) from Label OCR")
        dismiss()
    }
}

// MARK: - Product & Label Confirmation Cards

private struct ProductReviewCard: View {
    @State var model: BarcodeScannerView.ProductReviewModel
    let mealSlot: MealSlot
    let onSnapLabelInstead: () -> Void
    let onScanAgain: () -> Void
    let onLog: (BarcodeScannerView.ProductReviewModel) -> Void

    private var computed: (kcal: Int, p: Int, c: Int, f: Int) {
        if model.useGramsMode, let base = model.per100g {
            let factor = model.gramsAmount / 100.0
            return (
                Int(((base.calories ?? 0) * factor).rounded()),
                Int(((base.proteinGrams ?? 0) * factor).rounded()),
                Int(((base.carbsGrams ?? 0) * factor).rounded()),
                Int(((base.fatGrams ?? 0) * factor).rounded())
            )
        }
        let base = model.perServing ?? model.per100g ?? MacroSnapshot(calories: 0, proteinGrams: 0, carbsGrams: 0, fatGrams: 0)
        let s = model.servingsCount
        return (
            Int(((base.calories ?? 0) * s).rounded()),
            Int(((base.proteinGrams ?? 0) * s).rounded()),
            Int(((base.carbsGrams ?? 0) * s).rounded()),
            Int(((base.fatGrams ?? 0) * s).rounded())
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).font(.headline).lineLimit(2)
                    if let brand = model.brand {
                        Text(brand).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.fromLocalCache {
                    Text("Cached")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.18)))
                        .foregroundStyle(.green)
                }
            }

            if model.perServing != nil && model.per100g != nil {
                Picker("Basis", selection: $model.useGramsMode) {
                    Text("Servings").tag(false)
                    Text("Grams").tag(true)
                }
                .pickerStyle(.segmented)
            }

            if model.useGramsMode {
                HStack {
                    Text("Weight (g)").font(.subheadline)
                    Spacer()
                    TextField("100", value: $model.gramsAmount, format: .number)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .multilineTextAlignment(.trailing)
                }
            } else {
                HStack(spacing: 6) {
                    ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { mult in
                        Button {
                            model.servingsCount = mult
                        } label: {
                            Text("\(String(format: "%.2g", mult))×")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(abs(model.servingsCount - mult) < 0.01 ? Color.accentColor : Color(.tertiarySystemFill)))
                                .foregroundStyle(abs(model.servingsCount - mult) < 0.01 ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Text("\(computed.kcal) kcal")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                Spacer()
                Text("\(computed.p)g P · \(computed.c)g C · \(computed.f)g F")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if !model.qualityFlags.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
                    Text("Check macros against package label")
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("Snap Label", action: onSnapLabelInstead)
                        .font(.caption2.weight(.semibold))
                }
            }

            HStack(spacing: 10) {
                Button("Rescan", action: onScanAgain)
                    .buttonStyle(.bordered)
                Button("Add to \(mealSlot.displayName)") { onLog(model) }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct NutritionLabelReviewCard: View {
    @State var model: BarcodeScannerView.NutritionLabelReviewModel
    let mealSlot: MealSlot
    let onCancel: () -> Void
    let onSave: (BarcodeScannerView.NutritionLabelReviewModel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Verify Nutrition Label")
                .font(.headline)

            TextField("Product Name", text: $model.name)
                .textFieldStyle(.roundedBorder)
            TextField("Serving Size", text: $model.servingDescription)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                compactNumField("kcal", value: $model.calories)
                compactNumField("P (g)", value: $model.protein)
                compactNumField("C (g)", value: $model.carbs)
                compactNumField("F (g)", value: $model.fat)
            }

            if model.pendingBarcode != nil {
                Toggle("Remember for this barcode (offline reuse)", isOn: $model.rememberForBarcode)
                    .font(.caption)
            }
            Toggle("Also Save as Preset", isOn: $model.saveAsPreset)
                .font(.caption)

            HStack(spacing: 10) {
                Button("Cancel", action: onCancel).buttonStyle(.bordered)
                Button("Log to \(mealSlot.displayName)") { onSave(model) }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func compactNumField(_ title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
        }
    }
}

// MARK: - VisionKit DataScannerViewController Representable

private struct BarcodeDataScannerRepresentable: UIViewControllerRepresentable {
    @Binding var isScanning: Bool
    let onDetected: (String, BarcodeSymbology) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDetected: onDetected) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {
        if isScanning {
            if !uiViewController.isScanning {
                try? uiViewController.startScanning()
            }
        } else {
            if uiViewController.isScanning {
                uiViewController.stopScanning()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onDetected: (String, BarcodeSymbology) -> Void
        private var lastCode: String?
        private var lastDetectedAt: Date = .distantPast

        init(onDetected: @escaping (String, BarcodeSymbology) -> Void) {
            self.onDetected = onDetected
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item,
                   let payload = barcode.payloadStringValue,
                   !payload.isEmpty {
                    let now = Date()
                    if payload == lastCode && now.timeIntervalSince(lastDetectedAt) < 2.5 {
                        return
                    }
                    lastCode = payload
                    lastDetectedAt = now
                    dataScanner.stopScanning()
                    let sym: BarcodeSymbology
                    switch barcode.observation.symbology {
                    case .ean8: sym = .ean8
                    case .upce: sym = .upce
                    case .code128: sym = .code128
                    default: sym = .ean13
                    }
                    onDetected(payload, sym)
                    return
                }
            }
        }
    }
}
