import Foundation
import SwiftData
import Testing
@testable import FuelAndForge

@Suite("Gemini API Contract & Backup Service")
struct GeminiAndBackupTests {
    @Test("Markdown code fence stripping and InteractionResponseDTO trailing output_text extraction")
    func responseDecodingAndFenceStrip() throws {
        let fenced = "```json\n{\"ok\": true}\n```"
        #expect(GeminiClient.stripCodeFences(fenced) == "{\"ok\": true}")

        let body = """
        {
          "id": "v1_test",
          "status": "completed",
          "steps": [
            { "type": "thought", "content": [{ "type": "text", "text": "thinking..." }] },
            { "type": "model_output", "content": [{ "type": "text", "text": "{\\"a\\":1}" }] }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(InteractionResponseDTO.self, from: Data(body.utf8))
        #expect(decoded.outputText == "{\"a\":1}")
    }

    @Test("Timezone-less Fitdays ISO-8601 dates parse cleanly in local calendar (R-08)")
    func fitdaysLocalDateParsing() {
        let cal = Calendar(identifier: .gregorian)
        let d1 = DayKey.parseLocalISO8601("2026-12-29T07:15:00", calendar: cal)
        let d2 = DayKey.parseLocalISO8601("2026-12-29", calendar: cal)
        #expect(d1 != nil)
        #expect(d2 != nil)
        if let d1 {
            #expect(DayKey.from(d1, calendar: cal) == "2026-12-29")
        }
    }

    @Test("JSON backup export/import is strictly idempotent on Merge and excludes API key")
    @MainActor
    func backupRoundTripIdempotency() throws {
        let container = try FuelAndForgePersistence.makeModelContainer(inMemory: true)
        let context = container.mainContext
        let settings = AppSettingsRepository.canonical(in: context)
        settings.dailyCalorieTarget = 2600

        let entry = FoodEntry(
            dayKey: "2026-12-29",
            mealSlot: .postWorkout,
            name: "=SUM(A1:A2) Whey Shake",
            calories: 220,
            proteinGrams: 30,
            carbsGrams: 20,
            fatGrams: 2
        )
        FoodLogRepository.logEntry(entry, settings: settings, in: context)

        let jsonData = try BackupService.buildJSONBackup(in: context)
        let jsonString = String(decoding: jsonData, as: UTF8.self)
        #expect(!jsonString.contains("gemini_api_key"))

        // Re-importing identical backup in .merge mode inserts 0 and skips 1
        let summary1 = try BackupService.importJSON(jsonData, mode: .merge, in: context)
        #expect(summary1.foodEntriesInserted == 0)
        #expect(summary1.foodEntriesUpdated == 0)
        #expect(summary1.foodEntriesSkipped == 1)

        // CSV formula-injection hygiene (R-18)
        let csvData = try BackupService.buildFoodLogCSV(in: context)
        let csvText = String(decoding: csvData, as: UTF8.self)
        #expect(csvText.contains("'=SUM(A1:A2) Whey Shake"))
    }
}
