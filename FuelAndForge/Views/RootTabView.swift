import SwiftData
import SwiftUI

public enum AppTab: Hashable, Sendable {
    case diary
    case trends
    case workouts
    case settings
}

struct RootTabView: View {
    @Binding var selectedDayKey: String
    let healthKitManager: HealthKitManager

    @State private var selectedTab: AppTab = .diary

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Diary", systemImage: "fork.knife", value: AppTab.diary) {
                NavigationStack {
                    DiaryView(
                        selectedDayKey: $selectedDayKey,
                        healthKitManager: healthKitManager,
                        onOpenSettings: { selectedTab = .settings }
                    )
                }
            }

            Tab("Trends", systemImage: "chart.bar.xaxis", value: AppTab.trends) {
                NavigationStack {
                    TrendsView(
                        healthKitManager: healthKitManager,
                        onOpenDay: { dayKey in
                            selectedDayKey = dayKey
                            selectedTab = .diary
                        },
                        onOpenSettings: { selectedTab = .settings }
                    )
                }
            }

            Tab("Workouts", systemImage: "figure.run", value: AppTab.workouts) {
                NavigationStack {
                    WorkoutsView(healthKitManager: healthKitManager)
                }
            }

            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack {
                    SettingsView(healthKitManager: healthKitManager)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
    }
}
