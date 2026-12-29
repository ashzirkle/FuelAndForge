import Foundation
import SwiftData

public nonisolated enum FuelAndForgeMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [FuelAndForgeSchemaV1.self]
    }

    public static var stages: [MigrationStage] {
        []
    }
}

public nonisolated enum FuelAndForgePersistence {
    /// Flip to `true` after enrolling in the $99/yr Apple Developer Program and enabling iCloud/CloudKit capability.
    public static let cloudKitEnabled: Bool = false
    public static let cloudKitContainerID = "iCloud.com.zirkle.FuelAndForge"

    private static let syncedStoreFilename = "FuelAndForgeSynced.store"
    private static let localStoreFilename = "FuelAndForgeLocal.store"

    private static var appSupportDirectory: URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public static var syncedStoreURL: URL {
        appSupportDirectory.appendingPathComponent(syncedStoreFilename)
    }

    public static var localStoreURL: URL {
        appSupportDirectory.appendingPathComponent(localStoreFilename)
    }

    public static func makeModelContainer(inMemory: Bool = false) throws -> ModelContainer {
        let fullSchema = Schema(versionedSchema: FuelAndForgeSchemaV1.self)
        let syncedSchema = Schema(FuelAndForgeSchemaV1.syncedModels)
        let localSchema = Schema(FuelAndForgeSchemaV1.localOnlyModels)

        if inMemory {
            let syncedMem = ModelConfiguration(
                "FuelAndForgeSyncedPreview",
                schema: syncedSchema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
            let localMem = ModelConfiguration(
                "FuelAndForgeLocalPreview",
                schema: localSchema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
            return try ModelContainer(
                for: fullSchema,
                migrationPlan: FuelAndForgeMigrationPlan.self,
                configurations: [syncedMem, localMem]
            )
        }

        cleanupLegacyTemplateStoreIfPresent()

        let syncedCloudKit: ModelConfiguration.CloudKitDatabase = cloudKitEnabled
            ? .private(cloudKitContainerID)
            : .none

        let syncedConfig = ModelConfiguration(
            "FuelAndForgeSynced",
            schema: syncedSchema,
            url: syncedStoreURL,
            cloudKitDatabase: syncedCloudKit
        )

        // HARD INVARIANT (Apple Guideline 5.1.3): HealthKit-derived data NEVER touches CloudKit.
        let localConfig = ModelConfiguration(
            "FuelAndForgeLocal",
            schema: localSchema,
            url: localStoreURL,
            cloudKitDatabase: .none
        )

        return try ModelContainer(
            for: fullSchema,
            migrationPlan: FuelAndForgeMigrationPlan.self,
            configurations: [syncedConfig, localConfig]
        )
    }

    /// Deletes orphaned Xcode template `default.store*` files from the deleted `Item.self` boilerplate
    /// ONLY if our production `FuelAndForgeSynced.store` does not yet exist.
    private static func cleanupLegacyTemplateStoreIfPresent() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: syncedStoreURL.path) else { return }
        let dir = appSupportDirectory
        for suffix in ["default.store", "default.store-wal", "default.store-shm"] {
            let legacyURL = dir.appendingPathComponent(suffix)
            if fm.fileExists(atPath: legacyURL.path) {
                try? fm.removeItem(at: legacyURL)
            }
        }
    }
}
