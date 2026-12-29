import Foundation
import SwiftData
import SwiftUI
import UIKit

@main
struct FuelAndForgeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var healthKitManager = HealthKitManager()
    @State private var selectedDayKey: String = DayKey.today()
    @State private var lastKnownTodayKey: String = DayKey.today()

    let sharedModelContainer: ModelContainer

    init() {
        do {
            let container = try FuelAndForgePersistence.makeModelContainer(inMemory: false)
            _ = AppSettingsRepository.canonical(in: container.mainContext)
            self.sharedModelContainer = container
        } catch {
            fatalError("Could not initialize Fuel & Forge ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootTabView(
                selectedDayKey: $selectedDayKey,
                healthKitManager: healthKitManager
            )
            .task {
                await healthKitManager.checkAuthorizationStatus()
                await healthKitManager.refreshIfNeeded(
                    force: true,
                    modelContext: sharedModelContainer.mainContext
                )
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                handleCalendarRolloverIfNeeded()
                Task {
                    await healthKitManager.refreshIfNeeded(
                        force: false,
                        modelContext: sharedModelContainer.mainContext
                    )
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                handleCalendarRolloverIfNeeded(forceHealthKitSync: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                handleCalendarRolloverIfNeeded(forceHealthKitSync: true)
            }
        }
        .modelContainer(sharedModelContainer)
    }

    private func handleCalendarRolloverIfNeeded(forceHealthKitSync: Bool = false) {
        let currentToday = DayKey.today()
        if currentToday != lastKnownTodayKey {
            if selectedDayKey == lastKnownTodayKey {
                selectedDayKey = currentToday
            }
            lastKnownTodayKey = currentToday
            if forceHealthKitSync {
                Task {
                    await healthKitManager.refreshIfNeeded(
                        force: true,
                        modelContext: sharedModelContainer.mainContext
                    )
                }
            }
        }
    }
}
