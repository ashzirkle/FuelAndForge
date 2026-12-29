import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var settingsRows: [AppSettings]

    let healthKitManager: HealthKitManager

    @State private var lockedMacro: MacroAxis? = nil

    // Gemini Keychain UI state
    @State private var apiKeyDraft: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var storedKeyMask: String = ""
    @State private var isTestingConnection = false
    @State private var connectionResultMessage: String?
    @State private var connectionSucceeded: Bool?
    @State private var showRemoveKeyConfirm = false

    // Export / Import state
    @State private var jsonExportDoc: JSONBackupDocument?
    @State private var showJSONExporter = false
    @State private var csvExportDoc: CSVExportDocument?
    @State private var csvExportFilename: String = "FuelAndForge-FoodLog.csv"
    @State private var showCSVExporter = false
    @State private var showJSONImporter = false
    @State private var showCSVImporter = false
    @State private var pendingImportData: Data?
    @State private var pendingImportBackup: FuelAndForgeBackupV1?
    @State private var selectedImportMode: BackupImportMode = .merge
    @State private var showImportPreviewSheet = false
    @State private var showReplaceFinalConfirm = false
    @State private var backupStatusAlert: String?

    private var settings: AppSettings {
        settingsRows.first ?? AppSettingsRepository.canonical(in: modelContext)
    }

    private var resolvedTarget: ResolvedDayTarget { settings.resolvedTarget }

    var body: some View {
        Form {
            // Optional Personal Team 7-Day Profile Expiry Warning (R-06)
            if let profile = MobileProvisionParser.currentProfileStatus(), profile.isShortLivedPersonalTeam {
                Section("Personal Team Build Status") {
                    HStack {
                        Image(systemName: profile.shouldShowExpiryWarning ? "clock.badge.exclamationmark" : "checkmark.shield")
                            .foregroundStyle(profile.shouldShowExpiryWarning ? .orange : .green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Expires in \(profile.daysRemaining) day\(profile.daysRemaining == 1 ? "" : "s")")
                                .font(.subheadline.weight(.semibold))
                            Text("Re-run from Xcode before expiry (never delete the app). Export a JSON backup before switching to a Paid Developer Team.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // Section 1: Daily Nutrition Targets (100%-Locked Macro Split)
            Section {
                HStack {
                    Text("Daily Calorie Target")
                    Spacer()
                    TextField(
                        "2500",
                        value: Binding(
                            get: { settings.dailyCalorieTarget },
                            set: { newValue in
                                settings.dailyCalorieTarget = max(800, min(10_000, newValue))
                                persistSettingsAndRestampToday()
                            }
                        ),
                        format: .number
                    )
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 72)

                    Stepper(
                        "",
                        value: Binding(
                            get: { settings.dailyCalorieTarget },
                            set: { newValue in
                                settings.dailyCalorieTarget = newValue
                                persistSettingsAndRestampToday()
                            }
                        ),
                        in: 1000...8000,
                        step: 50
                    )
                    .labelsHidden()
                }

                // Visual 3-Color Macro Proportion Bar
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        Capsule().fill(Color.blue).frame(width: max(0, geo.size.width * Double(settings.proteinPercent) / 100.0))
                        Capsule().fill(Color.teal).frame(width: max(0, geo.size.width * Double(settings.carbsPercent) / 100.0))
                        Capsule().fill(Color.purple).frame(width: max(0, geo.size.width * Double(settings.fatPercent) / 100.0))
                    }
                }
                .frame(height: 10)
                .padding(.vertical, 4)

                // Quick Preset Chips
                HStack(spacing: 8) {
                    presetSplitChip("45/25/30", c: 45, f: 25, p: 30)
                    presetSplitChip("High P 35/25/40", c: 35, f: 25, p: 40)
                    presetSplitChip("Low C 20/40/40", c: 20, f: 40, p: 40)
                }

                macroSliderRow(
                    axis: .protein,
                    title: "Protein",
                    percent: settings.proteinPercent,
                    grams: resolvedTarget.proteinGrams,
                    color: .blue
                )
                macroSliderRow(
                    axis: .carbs,
                    title: "Carbs",
                    percent: settings.carbsPercent,
                    grams: resolvedTarget.carbsGrams,
                    color: .teal
                )
                macroSliderRow(
                    axis: .fat,
                    title: "Fat",
                    percent: settings.fatPercent,
                    grams: resolvedTarget.fatGrams,
                    color: .purple
                )
            } header: {
                Text("Daily Nutrition Targets")
            } footer: {
                // XM-07: Honest integer-rounded calorie reconciliation
                Text("\(resolvedTarget.proteinGrams)g P · \(resolvedTarget.carbsGrams)g C · \(resolvedTarget.fatGrams)g F (≈ \(resolvedTarget.roundedMacroCalories) kcal rounded · Total \(settings.macroSplit.total)%)")
                    .monospacedDigit()
            }

            // Section 2: Weekly Green Ring Tolerance (2-Mode Toggle)
            Section {
                Picker("Tolerance Mode", selection: Binding(
                    get: { settings.toleranceMode },
                    set: { mode in
                        settings.toleranceMode = mode
                        persistSettingsAndRestampToday()
                    }
                )) {
                    ForEach(RingToleranceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if settings.toleranceMode == .percent {
                    let pctInt = Int((settings.ringTolerancePercent * 100).rounded())
                    Stepper(
                        "Tolerance: ±\(pctInt)%",
                        value: Binding(
                            get: { pctInt },
                            set: { newVal in
                                settings.ringTolerancePercent = Double(newVal) / 100.0
                                persistSettingsAndRestampToday()
                            }
                        ),
                        in: 2...25,
                        step: 1
                    )
                    .monospacedDigit()
                } else {
                    Stepper(
                        "Tolerance: ±\(settings.ringToleranceCalories) kcal",
                        value: Binding(
                            get: { settings.ringToleranceCalories },
                            set: { newVal in
                                settings.ringToleranceCalories = newVal
                                persistSettingsAndRestampToday()
                            }
                        ),
                        in: 50...500,
                        step: 25
                    )
                    .monospacedDigit()
                }

                HStack {
                    Image(systemName: "circle.inset.filled")
                        .foregroundStyle(.green)
                    Text("Green Ring Zone")
                    Spacer()
                    Text("\(resolvedTarget.greenLowerBound) – \(resolvedTarget.greenUpperBound) kcal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .monospacedDigit()
                }
            } header: {
                Text("Weekly Green Ring Tolerance")
            }

            // Section 3: Preferences (Weight Unit + Week Start)
            Section("Display Preferences") {
                Picker("Weight Unit", selection: Binding(
                    get: { settings.weightUnit },
                    set: { newUnit in
                        settings.weightUnit = newUnit
                        settings.updatedAt = Date()
                        try? modelContext.save()
                    }
                )) {
                    ForEach(WeightUnit.allCases) { unit in
                        Text(unit.rawValue.uppercased()).tag(unit)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Start Week on Monday", isOn: Binding(
                    get: { settings.weekStartsOnMonday },
                    set: { newVal in
                        settings.weekStartsOnMonday = newVal
                        settings.updatedAt = Date()
                        try? modelContext.save()
                    }
                ))
            }

            // Section 4: Gemini AI Integration (Keychain)
            Section {
                HStack {
                    Text("Status")
                    Spacer()
                    Text(hasStoredKey ? "Saved in Keychain (\(storedKeyMask))" : "Not Configured")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(hasStoredKey ? .green : .secondary)
                }

                HStack {
                    SecureField(hasStoredKey ? "Paste new Gemini API key..." : "Paste Gemini API key...", text: $apiKeyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save") {
                        saveAPIKey()
                    }
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .fontWeight(.semibold)
                }

                Button {
                    Task { await testGeminiConnection() }
                } label: {
                    HStack {
                        Text("Test Connection (\(GeminiClient.modelID))")
                        Spacer()
                        if isTestingConnection {
                            ProgressView().controlSize(.small)
                        } else if let ok = connectionSucceeded {
                            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(ok ? .green : .orange)
                        }
                    }
                }
                .disabled((!hasStoredKey && apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || isTestingConnection)

                if let msg = connectionResultMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(connectionSucceeded == true ? .green : .orange)
                }

                if hasStoredKey {
                    Button("Remove API Key", role: .destructive) {
                        showRemoveKeyConfirm = true
                    }
                }
            } header: {
                Text("Gemini AI (Keychain)")
            } footer: {
                Text("Stored exclusively in iOS Keychain (WhenUnlockedThisDeviceOnly) and never included in JSON/CSV backups. All AI calls send store: false so photos are never retained on Google servers.")
            }

            // Section 5: Apple Health (Privacy-Accurate Read Status)
            Section {
                HStack {
                    Text("Read Access")
                    Spacer()
                    healthKitStatusBadge
                }
                if let lastSync = healthKitManager.lastSuccessfulSyncAt {
                    LabeledContent("Last Synced", value: lastSync.formatted(date: .omitted, time: .shortened))
                }
                Button(healthKitManager.authState == .notDetermined ? "Connect Apple Health" : "Refresh Apple Health Data") {
                    Task {
                        if healthKitManager.authState == .notDetermined {
                            await healthKitManager.requestAuthorization(modelContext: modelContext)
                        } else {
                            await healthKitManager.refreshIfNeeded(force: true, modelContext: modelContext)
                        }
                    }
                }
            } header: {
                Text("Apple Health (HealthKit)")
            } footer: {
                Text("Apple hides whether read permissions were denied. If Watch activity, workouts, or Fitdays weight aren't appearing, verify read toggles in Apple Health → Sharing → Apps → Fuel & Forge.")
            }

            // Section 6: Backup & Data Portability (JSON + CSV)
            Section {
                Button {
                    exportJSON()
                } label: {
                    Label("Export Full Backup (JSON)", systemImage: "square.and.arrow.up")
                }

                Button {
                    exportCSV(isFood: true)
                } label: {
                    Label("Export Food Log (CSV)", systemImage: "tablecells")
                }

                Button {
                    exportCSV(isFood: false)
                } label: {
                    Label("Export Body Composition Log (CSV)", systemImage: "scalemass")
                }

                Button {
                    showJSONImporter = true
                } label: {
                    Label("Import Backup (JSON)...", systemImage: "square.and.arrow.down")
                }

                Button {
                    showCSVImporter = true
                } label: {
                    Label("Import Food or Body Log (CSV)...", systemImage: "doc.badge.plus")
                }
            } header: {
                Text("Backup & Restore (Files / Share Sheet)")
            } footer: {
                Text("JSON restores all meals, presets, cached barcodes, fast days, Fitdays scans, and settings (excluding your Keychain Gemini key). Always export a JSON backup before upgrading from a Free Personal Team to a Paid Apple Developer Team.")
            }

            // Section 7: About & Attribution
            Section("About") {
                LabeledContent("Version", value: "1.0")
                LabeledContent("Storage", value: "Local SwiftData (CloudKit-Ready)")
                Text("Barcode data © Open Food Facts contributors (ODbL). Built for local-first personal tracking.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .onAppear { reloadKeychainState() }
        .confirmationDialog("Remove Gemini API Key?", isPresented: $showRemoveKeyConfirm, titleVisibility: .visible) {
            Button("Remove Key", role: .destructive) {
                try? KeychainHelper().deleteGeminiAPIKey()
                apiKeyDraft = ""
                connectionResultMessage = nil
                connectionSucceeded = nil
                reloadKeychainState()
            }
            Button("Cancel", role: .cancel) {}
        }
        .fileExporter(
            isPresented: $showJSONExporter,
            document: jsonExportDoc,
            contentType: .json,
            defaultFilename: "FuelAndForge-Backup-\(DayKey.today())"
        ) { result in
            if case .failure(let err) = result {
                backupStatusAlert = "Export failed: \(err.localizedDescription)"
            }
        }
        .fileExporter(
            isPresented: $showCSVExporter,
            document: csvExportDoc,
            contentType: .commaSeparatedText,
            defaultFilename: csvExportFilename
        ) { result in
            if case .failure(let err) = result {
                backupStatusAlert = "CSV export failed: \(err.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $showJSONImporter, allowedContentTypes: [.json]) { result in
            handleJSONFileSelection(result)
        }
        .fileImporter(isPresented: $showCSVImporter, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            handleCSVFileSelection(result)
        }
        .sheet(isPresented: $showImportPreviewSheet) {
            if let backup = pendingImportBackup {
                jsonImportPreviewSheet(backup)
            }
        }
        .alert("Backup & Restore", isPresented: Binding(
            get: { backupStatusAlert != nil },
            set: { if !$0 { backupStatusAlert = nil } }
        )) {
            Button("OK") { backupStatusAlert = nil }
        } message: {
            Text(backupStatusAlert ?? "")
        }
    }

    // MARK: - Macro Split Controls (Guaranteed 100%)

    private func presetSplitChip(_ label: String, c: Int, f: Int, p: Int) -> some View {
        let isMatch = settings.carbsPercent == c && settings.fatPercent == f && settings.proteinPercent == p
        return Button {
            settings.carbsPercent = c
            settings.fatPercent = f
            settings.proteinPercent = p
            persistSettingsAndRestampToday()
        } label: {
            Text(label)
                .font(.caption2.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Capsule().fill(isMatch ? Color.accentColor : Color(.tertiarySystemFill)))
                .foregroundStyle(isMatch ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private func macroSliderRow(axis: MacroAxis, title: String, percent: Int, grams: Int, color: Color) -> some View {
        let isLocked = (lockedMacro == axis)
        return VStack(spacing: 4) {
            HStack {
                Button {
                    lockedMacro = isLocked ? nil : axis
                } label: {
                    Image(systemName: isLocked ? "lock.fill" : "lock.open")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isLocked ? color : .secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)

                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(percent)% · \(grams) g")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
            }

            Slider(
                value: Binding(
                    get: { Double(percent) },
                    set: { newDouble in
                        let updated = MacroTargetCalculator.rebalance(
                            current: settings.macroSplit,
                            changing: axis,
                            to: Int(newDouble.rounded()),
                            locked: lockedMacro
                        )
                        settings.carbsPercent = updated.carbs
                        settings.fatPercent = updated.fat
                        settings.proteinPercent = updated.protein
                        persistSettingsAndRestampToday()
                    }
                ),
                in: 0...100,
                step: 1
            )
            .tint(color)
            .disabled(isLocked)
        }
        .padding(.vertical, 2)
    }

    private var healthKitStatusBadge: some View {
        let hasAnyData = !healthKitManager.dailyActivity30d.isEmpty
            || !healthKitManager.recentWorkouts.isEmpty
            || !healthKitManager.bodyMeasurements.isEmpty
        if healthKitManager.authState == .unavailable {
            return Text("Unavailable").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        if healthKitManager.authState == .notDetermined {
            return Text("Not Requested").font(.caption.weight(.semibold)).foregroundStyle(.orange)
        }
        if hasAnyData {
            return Text("Active").font(.caption.weight(.semibold)).foregroundStyle(.green)
        }
        return Text("Requested · No data found").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func jsonImportPreviewSheet(_ backup: FuelAndForgeBackupV1) -> some View {
        NavigationStack {
            Form {
                Section("Backup Contents") {
                    LabeledContent("Exported", value: backup.exportedAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Food Entries", value: "\(backup.foodEntries.count)")
                    LabeledContent("Saved Presets", value: "\(backup.mealPresets.count)")
                    LabeledContent("Cached Barcodes", value: "\(backup.cachedBarcodeFoods.count)")
                    LabeledContent("Day Statuses", value: "\(backup.dayStatuses.count)")
                    LabeledContent("Fitdays Scans", value: "\(backup.fitdaysOCRReports.count)")
                }
                Section("Import Mode") {
                    Picker("Mode", selection: $selectedImportMode) {
                        ForEach(BackupImportMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            .navigationTitle("Import Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showImportPreviewSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selectedImportMode == .replace ? "Replace..." : "Merge") {
                        if selectedImportMode == .replace {
                            showReplaceFinalConfirm = true
                        } else {
                            performJSONImport(mode: .merge)
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog("Replace All Local Data?", isPresented: $showReplaceFinalConfirm, titleVisibility: .visible) {
                Button("Erase & Restore Backup", role: .destructive) {
                    performJSONImport(mode: .replace)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This replaces all local meals, presets, fast days, Fitdays scans, and settings with the backup file. A safety rollback file is saved automatically before erasing.")
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Actions

    private func persistSettingsAndRestampToday() {
        settings.updatedAt = Date()
        try? modelContext.save()
        // R-11: Restamp today's DayStatus immediately while leaving past days' historical snapshots intact
        _ = DayStatusRepository.ensureStamped(
            for: DayKey.today(),
            settings: settings,
            forceRestampIfToday: true,
            in: modelContext
        )
    }

    private func reloadKeychainState() {
        if let secret = try? KeychainHelper().loadGeminiAPIKey() {
            hasStoredKey = true
            storedKeyMask = secret.maskedPreview
        } else {
            hasStoredKey = false
            storedKeyMask = ""
        }
    }

    private func saveAPIKey() {
        do {
            try KeychainHelper().saveGeminiAPIKey(apiKeyDraft)
            apiKeyDraft = ""
            connectionResultMessage = "Saved securely in iOS Keychain."
            connectionSucceeded = true
            reloadKeychainState()
        } catch {
            connectionResultMessage = error.localizedDescription
            connectionSucceeded = false
        }
    }

    private func testGeminiConnection() async {
        isTestingConnection = true
        connectionResultMessage = nil
        connectionSucceeded = nil
        defer { isTestingConnection = false }

        do {
            let override = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            let tokens = try await GeminiClient.shared.testConnection(overrideAPIKey: override.isEmpty ? nil : override)
            connectionSucceeded = true
            connectionResultMessage = "Connected to \(GeminiClient.modelID) (\(tokens) tokens)."
        } catch {
            connectionSucceeded = false
            connectionResultMessage = error.localizedDescription
        }
    }

    private func exportJSON() {
        do {
            let data = try BackupService.buildJSONBackup(in: modelContext)
            jsonExportDoc = JSONBackupDocument(data: data)
            showJSONExporter = true
        } catch {
            backupStatusAlert = "JSON backup failed: \(error.localizedDescription)"
        }
    }

    private func exportCSV(isFood: Bool) {
        do {
            let data = isFood
                ? try BackupService.buildFoodLogCSV(in: modelContext)
                : try BackupService.buildBodyLogCSV(in: modelContext)
            csvExportFilename = isFood
                ? "FuelAndForge-FoodLog-\(DayKey.today())"
                : "FuelAndForge-BodyLog-\(DayKey.today())"
            csvExportDoc = CSVExportDocument(data: data)
            showCSVExporter = true
        } catch {
            backupStatusAlert = "CSV export failed: \(error.localizedDescription)"
        }
    }

    private func handleJSONFileSelection(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let err):
            backupStatusAlert = "Could not open file: \(err.localizedDescription)"
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let decoded = try BackupService.decodeAndValidateJSON(data)
                pendingImportData = data
                pendingImportBackup = decoded
                selectedImportMode = .merge
                showImportPreviewSheet = true
            } catch {
                backupStatusAlert = "Invalid backup JSON: \(error.localizedDescription)"
            }
        }
    }

    private func performJSONImport(mode: BackupImportMode) {
        guard let data = pendingImportData else { return }
        do {
            let summary = try BackupService.importJSON(data, mode: mode, in: modelContext)
            showImportPreviewSheet = false
            backupStatusAlert = "Import complete: \(summary.foodEntriesInserted) food entries added, \(summary.foodEntriesUpdated) updated, \(summary.mealPresetsMerged) presets merged, \(summary.fitdaysReportsMerged) Fitdays scans merged."
        } catch {
            showImportPreviewSheet = false
            backupStatusAlert = "Import failed: \(error.localizedDescription)"
        }
    }

    private func handleCSVFileSelection(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let err):
            backupStatusAlert = "Could not open CSV: \(err.localizedDescription)"
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let summary = try BackupService.importCSV(data, in: modelContext)
                backupStatusAlert = "CSV imported: \(summary.foodEntriesInserted) food rows added, \(summary.fitdaysReportsMerged) body rows added."
            } catch {
                backupStatusAlert = "CSV import failed: \(error.localizedDescription)"
            }
        }
    }
}
