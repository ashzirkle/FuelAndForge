import Foundation
import SwiftData
import Testing
@testable import FuelAndForge

@Suite("CloudKit & Guideline 5.1.3 Schema Compliance")
struct CloudKitShapeTests {
    @Test("Synced models satisfy strict CloudKit rules and exclude HealthKitBodyCache (R-01)")
    func syncedSchemaIsCloudKitSafeAndHealthKitIsolated() throws {
        let syncedSchema = Schema(FuelAndForgeSchemaV1.syncedModels)
        #expect(syncedSchema.entities.count == 7)

        let syncedNames = Set(syncedSchema.entities.map(\.name))
        #expect(!syncedNames.contains("HealthKitBodyCache"))

        let localSchema = Schema(FuelAndForgeSchemaV1.localOnlyModels)
        #expect(localSchema.entities.count == 1)
        #expect(localSchema.entities.first?.name == "HealthKitBodyCache")

        for entity in syncedSchema.entities {
            #expect(entity.uniquenessConstraints.isEmpty, "Entity \(entity.name) must not declare uniqueness constraints.")

            for attribute in entity.attributes {
                #expect(!attribute.options.contains(.unique), "\(entity.name).\(attribute.name) cannot be @Attribute(.unique).")
                #expect(attribute.name != "healthKitSampleUUID", "Synced entity \(entity.name) must not hold HealthKit sample UUIDs.")
                if !attribute.isOptional {
                    #expect(attribute.defaultValue != nil, "\(entity.name).\(attribute.name) must have an inline default value.")
                }
            }

            for relationship in entity.relationships {
                #expect(relationship.isOptional, "\(entity.name).\(relationship.name) must be optional for CloudKit.")
                #expect(relationship.inverseName != nil, "\(entity.name).\(relationship.name) must declare an inverse.")
                #expect(relationship.deleteRule != .deny, "\(entity.name).\(relationship.name) cannot use .deny deleteRule.")
            }
        }
    }

    @Test("In-memory dual-configuration ModelContainer boots cleanly")
    func inMemoryDualContainerBoots() throws {
        let container = try FuelAndForgePersistence.makeModelContainer(inMemory: true)
        #expect(container.configurations.count == 2)
    }
}
