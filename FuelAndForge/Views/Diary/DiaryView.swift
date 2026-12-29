import SwiftData
import SwiftUI

struct DiaryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \FoodEntry.loggedAt, order: .forward) private var allEntries: [FoodEntry]
    @Query private var allStatuses: [DayStatus]
    @Query private var settingsRows: [AppSettings]

    @Binding var selectedDayKey: String
    let healthKitManager: HealthKitManager
    let onOpenSettings: () -> Void

    @State private var activeLoggerSlot: MealSlot?
    @State private var editingEntry: FoodEntry?
    @State private var showDatePicker = false
    @State private var showCopyPrevDaySheet = false
    @State private var showFastConflictDialog = false
    @State private var savePresetSlot: MealSlot?
    @State private var newPresetName: String = ""
    @State private var toastMessage: String?
    @State private var undoAction: (() -> Void)?
    @State private var dismissedExpiryBanner = false

    private var settings: AppSettings {
        settingsRows.first ?? AppSettingsRepository.canonical(in: modelContext)
    }

    private var todayKey: String { DayKey.today() }
    private var yesterdayKey: String { DayKey.adding(days: -1, to: selectedDayKey) ?? selectedDayKey }

    private var entriesByDay: [String: [FoodEntry]] {
        Dictionary(grouping: allEntries, by: \.dayKey)
    }

    private var statusesByDay: [String: DayStatus] {
        var map: [String: DayStatus] = [:]
        for s in allStatuses {
            if let existing = map[s.dayKey] {
                if s.updatedAt > existing.updatedAt { map[s.dayKey] = s }
            } else {
                map[s.dayKey] = s
            }
        }
        return map
    }

    private var selectedDayEntries: [FoodEntry] { entriesByDay[selectedDayKey] ?? [] }
    private var selectedDayStatus: DayStatus? { statusesByDay[selectedDayKey] }
    private var resolvedTarget: ResolvedDayTarget {
        selectedDayStatus?.resolvedTarget(fallback: settings) ?? settings.resolvedTarget
    }

    private var loggedCalories: Double { selectedDayEntries.reduce(0) { $0 + $1.calories } }
    private var loggedProtein: Double { selectedDayEntries.reduce(0) { $0 + $1.proteinGrams } }
    private var loggedCarbs: Double { selectedDayEntries.reduce(0) { $0 + $1.carbsGrams } }
    private var loggedFat: Double { selectedDayEntries.reduce(0) { $0 + $1.fatGrams } }

    private var isIntentionalFast: Bool {
        loggedCalories == 0 && (selectedDayStatus?.isIntentionalFast ?? false)
    }

    private var suspectedPartialYesterday: SuspectedPartialDay? {
        guard selectedDayKey == todayKey else { return nil }
        let yKey = DayKey.yesterday()
        let yEntries = entriesByDay[yKey] ?? []
        let yCals = yEntries.reduce(0.0) { $0 + $1.calories }
        let yStatus = statusesByDay[yKey]
        let yTarget = yStatus?.resolvedTarget(fallback: settings).calories ?? settings.dailyCalorieTarget
        let input = DailyEnergyInput(
            dayKey: yKey,
            loggedCalories: yCals,
            targetCalories: yTarget,
            isIntentionalFast: yStatus?.isIntentionalFast ?? false,
            isExcludedFromTDEE: yStatus?.isExcludedFromTDEE ?? false,
            isPartialLogConfirmedComplete: yStatus?.isPartialLogConfirmedComplete ?? false
        )
        guard input.isSuspectedPartialLog(todayKey: todayKey) else { return nil }
        return SuspectedPartialDay(dayKey: yKey, loggedCalories: Int(yCals.rounded()), targetCalories: yTarget)
    }

    private var personalTeamExpiryStatus: ProvisioningProfileStatus? {
        guard !dismissedExpiryBanner else { return nil }
        guard let status = MobileProvisionParser.currentProfileStatus(), status.shouldShowExpiryWarning else {
            return nil
        }
        return status
    }

    private var showQuickSetupCard: Bool {
        guard !settings.hasDismissedQuickSetup else { return false }
        let needsHK = healthKitManager.authState == .notDetermined
        let needsKey = !KeychainHelper().hasGeminiAPIKey()
        return needsHK || needsKey
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            List {
                // Header Cards Section (transparent rows so custom rounded cards sit cleanly on systemGroupedBackground)
                Section {
                    VStack(spacing: 12) {
                        WeeklyTargetRingsStrip(
                            selectedDayKey: $selectedDayKey,
                            weekStartsOnMonday: settings.weekStartsOnMonday,
                            settings: settings,
                            entriesByDay: entriesByDay,
                            statusesByDay: statusesByDay
                        )

                        DailySummaryCard(
                            target: resolvedTarget,
                            loggedCalories: loggedCalories,
                            loggedProtein: loggedProtein,
                            loggedCarbs: loggedCarbs,
                            loggedFat: loggedFat,
                            isIntentionalFast: isIntentionalFast,
                            onStepDay: { delta in
                                if let next = DayKey.adding(days: delta, to: selectedDayKey) {
                                    withAnimation(.snappy(duration: 0.25)) { selectedDayKey = next }
                                }
                            }
                        )

                        WatchActivityStrip(
                            authState: healthKitManager.authState,
                            activity: healthKitManager.activity(for: selectedDayKey),
                            onConnectHealthKit: {
                                Task { await healthKitManager.requestAuthorization(modelContext: modelContext) }
                            }
                        )

                        if let expiry = personalTeamExpiryStatus {
                            personalTeamExpiryBanner(expiry)
                        }

                        if showQuickSetupCard {
                            quickSetupCard
                        }

                        if let partial = suspectedPartialYesterday {
                            partialLogReviewBanner(partial)
                        }

                        if loggedCalories == 0 && selectedDayKey <= todayKey {
                            intentionalFastChip
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                // 5 Fixed Meal Slots — native List Sections enable unimpeded .swipeActions (Delete + Duplicate)
                ForEach(MealSlot.allCases) { slot in
                    let slotEntries = selectedDayEntries.filter { $0.mealSlot == slot }
                    let prevSlotHasItems = (entriesByDay[yesterdayKey] ?? []).contains { $0.mealSlot == slot }

                    Section {
                        MealSlotHeaderRow(
                            slot: slot,
                            entries: slotEntries,
                            hasYesterdayEntries: prevSlotHasItems,
                            onAddTapped: { activeLoggerSlot = slot },
                            onCopyYesterdaySlot: { copyYesterdaySlot(slot) },
                            onSaveAsPreset: {
                                newPresetName = "\(slot.displayName) Meal"
                                savePresetSlot = slot
                            },
                            onClearSlot: { clearSlot(slot) }
                        )

                        ForEach(slotEntries) { entry in
                            FoodEntryRowView(entry: entry)
                                .contentShape(Rectangle())
                                .onTapGesture { editingEntry = entry }
                                .contextMenu {
                                    Button("Edit", systemImage: "pencil") { editingEntry = entry }
                                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicateEntry(entry) }
                                    Button("Delete", systemImage: "trash", role: .destructive) { deleteEntry(entry) }
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        deleteEntry(entry)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    Button {
                                        duplicateEntry(entry)
                                    } label: {
                                        Label("Duplicate", systemImage: "plus.square.on.square")
                                    }
                                    .tint(.blue)
                                }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(12)
            .refreshable {
                await healthKitManager.refreshIfNeeded(force: true, modelContext: modelContext)
            }

            if let toastMessage {
                HStack(spacing: 12) {
                    Text(toastMessage)
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    if let undoAction {
                        Button("Undo") {
                            undoAction()
                            withAnimation { self.toastMessage = nil }
                        }
                        .font(.subheadline.weight(.bold))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if selectedDayKey != todayKey {
                    Button("Today") {
                        withAnimation(.snappy) { selectedDayKey = todayKey }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            ToolbarItem(placement: .principal) {
                Button {
                    showDatePicker = true
                } label: {
                    HStack(spacing: 4) {
                        Text(WeekCalendarHelper.navTitle(for: selectedDayKey))
                            .font(.headline)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showDatePicker) {
                    DatePicker(
                        "Select Date",
                        selection: Binding(
                            get: { DayKey.date(from: selectedDayKey) ?? Date() },
                            set: { newDate in
                                selectedDayKey = DayKey.from(newDate)
                                showDatePicker = false
                            }
                        ),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .padding()
                    .frame(width: 320)
                    .presentationCompactAdaptation(.popover)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        handleFastDayToggle(!isIntentionalFast)
                    } label: {
                        Label(
                            isIntentionalFast ? "Remove Intentional Fast Day" : "Mark as Intentional Fast Day",
                            systemImage: "moon.stars"
                        )
                    }

                    Button {
                        showCopyPrevDaySheet = true
                    } label: {
                        Label("Copy Previous Day...", systemImage: "doc.on.doc")
                    }
                    .disabled((entriesByDay[yesterdayKey] ?? []).isEmpty)

                    if !selectedDayEntries.isEmpty {
                        Divider()
                        Button(role: .destructive) {
                            clearEntireDay()
                        } label: {
                            Label("Clear All Entries Today", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }

                Button {
                    activeLoggerSlot = defaultSlotForCurrentTime()
                } label: {
                    Image(systemName: "plus")
                        .fontWeight(.semibold)
                }
                .accessibilityLabel("Log Food")
            }
        }
        .sheet(item: $activeLoggerSlot) { slot in
            FoodLoggerSheet(
                dayKey: selectedDayKey,
                initialSlot: slot,
                yesterdayEntries: entriesByDay[yesterdayKey] ?? [],
                settings: settings,
                onOpenSettings: onOpenSettings,
                onDidLog: { message in showToast(message) }
            )
        }
        .sheet(item: $editingEntry) { entry in
            EditFoodEntrySheet(entry: entry) {
                deleteEntry(entry)
            }
        }
        .sheet(isPresented: $showCopyPrevDaySheet) {
            CopyPreviousDaySheet(
                sourceDayKey: yesterdayKey,
                destinationDayKey: selectedDayKey,
                sourceEntries: entriesByDay[yesterdayKey] ?? [],
                settings: settings,
                onCopied: { count in
                    showToast("Copied \(count) item\(count == 1 ? "" : "s") from \(WeekCalendarHelper.navTitle(for: yesterdayKey))")
                }
            )
        }
        .confirmationDialog(
            "Mark as Intentional Fast Day?",
            isPresented: $showFastConflictDialog,
            titleVisibility: .visible
        ) {
            Button("Clear Food & Mark Fast", role: .destructive) {
                DayStatusRepository.setIntentionalFast(
                    true,
                    for: selectedDayKey,
                    clearExistingFood: true,
                    settings: settings,
                    in: modelContext
                )
                showToast("Marked as Intentional Fast Day (0 kcal)")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This day already has \(Int(loggedCalories.rounded())) kcal logged. Marking as an Intentional Fast Day sets intake to 0 kcal for Adaptive TDEE calculations.")
        }
        .alert("Save Slot as Preset", isPresented: Binding(
            get: { savePresetSlot != nil },
            set: { if !$0 { savePresetSlot = nil } }
        )) {
            TextField("Preset Name", text: $newPresetName)
            Button("Save") {
                if let slot = savePresetSlot {
                    let items = selectedDayEntries.filter { $0.mealSlot == slot }
                    if !items.isEmpty {
                        FoodLogRepository.saveSlotAsPreset(name: newPresetName, slot: slot, entries: items, in: modelContext)
                        showToast("Saved preset \"\(newPresetName)\"")
                    }
                }
                savePresetSlot = nil
            }
            Button("Cancel", role: .cancel) { savePresetSlot = nil }
        } message: {
            Text("Save all items currently in this slot as a 1-tap reusable meal preset.")
        }
    }

    // MARK: - Subviews

    private var intentionalFastChip: some View {
        HStack(spacing: 10) {
            Image(systemName: isIntentionalFast ? "moon.stars.fill" : "moon.stars")
                .foregroundStyle(.indigo)
            VStack(alignment: .leading, spacing: 1) {
                Text("Intentional Fast Day")
                    .font(.subheadline.weight(.semibold))
                Text(isIntentionalFast ? "Counted as 0 kcal in Adaptive TDEE" : "Toggle so 0 kcal counts in Adaptive TDEE")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { isIntentionalFast },
                set: { handleFastDayToggle($0) }
            ))
            .labelsHidden()
            .tint(.indigo)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isIntentionalFast ? Color.indigo.opacity(0.12) : Color(.secondarySystemGroupedBackground))
        )
    }

    private var quickSetupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Quick Setup", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Dismiss") {
                    settings.hasDismissedQuickSetup = true
                    settings.updatedAt = Date()
                    try? modelContext.save()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }

            if healthKitManager.authState == .notDetermined {
                HStack {
                    Text("Connect Apple Health (Watch, Scale & Workouts)")
                        .font(.caption)
                    Spacer()
                    Button("Connect") {
                        Task { await healthKitManager.requestAuthorization(modelContext: modelContext) }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }

            if !KeychainHelper().hasGeminiAPIKey() {
                HStack {
                    Text("Add Gemini API key for Photo/Label/Fitdays AI")
                        .font(.caption)
                    Spacer()
                    Button("Settings", action: onOpenSettings)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func personalTeamExpiryBanner(_ status: ProvisioningProfileStatus) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock.badge.exclamationmark")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("Personal dev build expires in \(status.daysRemaining) day\(status.daysRemaining == 1 ? "" : "s")")
                    .font(.caption.weight(.semibold))
                Text("Re-run from Xcode (do NOT delete the app) and export a JSON backup in Settings.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                dismissedExpiryBanner = true
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
    }

    private func partialLogReviewBanner(_ partial: SuspectedPartialDay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                Text("Yesterday only has \(partial.loggedCalories) kcal logged")
                    .font(.caption.weight(.semibold))
            }
            Text("Excluded from Adaptive TDEE until confirmed so partial logs don't skew your expenditure.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Finish Logging") {
                    selectedDayKey = partial.dayKey
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)

                Button("Exclude") {
                    let s = DayStatusRepository.ensureStamped(for: partial.dayKey, settings: settings, in: modelContext)
                    s.isExcludedFromTDEE = true
                    s.updatedAt = Date()
                    try? modelContext.save()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Keep Complete") {
                    let s = DayStatusRepository.ensureStamped(for: partial.dayKey, settings: settings, in: modelContext)
                    s.isPartialLogConfirmedComplete = true
                    s.isExcludedFromTDEE = false
                    s.updatedAt = Date()
                    try? modelContext.save()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
    }

    // MARK: - Actions

    private func handleFastDayToggle(_ enable: Bool) {
        if enable && loggedCalories > 0 {
            showFastConflictDialog = true
            return
        }
        DayStatusRepository.setIntentionalFast(
            enable,
            for: selectedDayKey,
            clearExistingFood: false,
            settings: settings,
            in: modelContext
        )
        showToast(enable ? "Marked as Intentional Fast Day (0 kcal)" : "Intentional Fast Day removed")
    }

    private func copyYesterdaySlot(_ slot: MealSlot) {
        let count = FoodLogRepository.copyEntries(
            from: yesterdayKey,
            to: selectedDayKey,
            slots: [slot],
            destinationSlotOverride: slot,
            settings: settings,
            in: modelContext
        )
        if count > 0 {
            showToast("Copied \(count) item\(count == 1 ? "" : "s") into \(slot.displayName)")
        }
    }

    private func duplicateEntry(_ entry: FoodEntry) {
        let copy = FoodEntry(
            dayKey: entry.dayKey,
            mealSlot: entry.mealSlot,
            name: entry.name,
            brand: entry.brand,
            source: .copied,
            barcode: entry.barcode,
            servingDescription: entry.servingDescription,
            servings: entry.servings,
            calories: entry.calories,
            proteinGrams: entry.proteinGrams,
            carbsGrams: entry.carbsGrams,
            fatGrams: entry.fatGrams,
            sourcePresetID: entry.sourcePresetID
        )
        FoodLogRepository.logEntry(copy, settings: settings, in: modelContext)
        showToast("Duplicated \(entry.name)")
    }

    private func deleteEntry(_ entry: FoodEntry) {
        let backup = (
            dayKey: entry.dayKey, slot: entry.mealSlot, name: entry.name, brand: entry.brand,
            source: entry.source, barcode: entry.barcode, servingDesc: entry.servingDescription,
            servings: entry.servings, cals: entry.calories, p: entry.proteinGrams,
            c: entry.carbsGrams, f: entry.fatGrams, assumptions: entry.aiAssumptions,
            conf: entry.aiConfidence, presetID: entry.sourcePresetID, loggedAt: entry.loggedAt
        )
        modelContext.delete(entry)
        try? modelContext.save()
        showToast("Deleted \(backup.name)") {
            let restored = FoodEntry(
                dayKey: backup.dayKey, mealSlot: backup.slot, name: backup.name, brand: backup.brand,
                source: backup.source, barcode: backup.barcode, servingDescription: backup.servingDesc,
                servings: backup.servings, calories: backup.cals, proteinGrams: backup.p,
                carbsGrams: backup.c, fatGrams: backup.f, aiAssumptions: backup.assumptions,
                aiConfidence: backup.conf, sourcePresetID: backup.presetID, loggedAt: backup.loggedAt
            )
            FoodLogRepository.logEntry(restored, settings: settings, in: modelContext)
        }
    }

    private func clearSlot(_ slot: MealSlot) {
        let toRemove = selectedDayEntries.filter { $0.mealSlot == slot }
        for e in toRemove { modelContext.delete(e) }
        try? modelContext.save()
        showToast("Cleared \(slot.displayName)")
    }

    private func clearEntireDay() {
        for e in selectedDayEntries { modelContext.delete(e) }
        try? modelContext.save()
        showToast("Cleared all entries")
    }

    private func defaultSlotForCurrentTime() -> MealSlot {
        let hour = Calendar.autoupdatingCurrent.component(.hour, from: Date())
        switch hour {
        case 5..<11: return .breakfast
        case 11..<15: return .lunch
        case 15..<17: return .snacks
        case 17..<22: return .dinner
        default: return .snacks
        }
    }

    private func showToast(_ message: String, undo: (() -> Void)? = nil) {
        undoAction = undo
        withAnimation(.snappy) { toastMessage = message }
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            if toastMessage == message {
                withAnimation(.easeOut) {
                    toastMessage = nil
                    undoAction = nil
                }
            }
        }
    }
}

// MARK: - Copy Previous Day Checklist Sheet

struct CopyPreviousDaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let sourceDayKey: String
    let destinationDayKey: String
    let sourceEntries: [FoodEntry]
    let settings: AppSettings
    let onCopied: (Int) -> Void

    @State private var selectedSlots: Set<MealSlot> = []

    private var populatedSlots: [MealSlot] {
        MealSlot.allCases.filter { slot in sourceEntries.contains { $0.mealSlot == slot } }
    }

    private var selectedCalories: Int {
        Int(sourceEntries.filter { selectedSlots.contains($0.mealSlot) }.reduce(0.0) { $0 + $1.calories }.rounded())
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Select Slots from \(WeekCalendarHelper.navTitle(for: sourceDayKey))") {
                    ForEach(populatedSlots) { slot in
                        let items = sourceEntries.filter { $0.mealSlot == slot }
                        let kcal = Int(items.reduce(0.0) { $0 + $1.calories }.rounded())
                        let isSelected = selectedSlots.contains(slot)

                        Button {
                            if isSelected { selectedSlots.remove(slot) } else { selectedSlots.insert(slot) }
                        } label: {
                            HStack {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                VStack(alignment: .leading) {
                                    Text(slot.displayName).font(.subheadline.weight(.semibold))
                                    Text("\(items.count) item\(items.count == 1 ? "" : "s")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(kcal) kcal")
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                    .monospacedDigit()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Copy Previous Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Copy (\(selectedCalories) kcal)") {
                        let count = FoodLogRepository.copyEntries(
                            from: sourceDayKey,
                            to: destinationDayKey,
                            slots: selectedSlots,
                            settings: settings,
                            in: modelContext
                        )
                        onCopied(count)
                        dismiss()
                    }
                    .disabled(selectedSlots.isEmpty)
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                selectedSlots = Set(populatedSlots)
            }
        }
        .presentationDetents([.medium])
    }
}
