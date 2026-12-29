import Foundation
import OSLog

// MARK: - Typed Errors

public nonisolated enum GeminiClientError: LocalizedError, Sendable, Equatable {
    case missingAPIKey
    case invalidAPIKey(statusCode: Int, message: String?)
    case rateLimited(retryAfterSeconds: TimeInterval?)
    case badRequest(message: String)
    case serverError(statusCode: Int, message: String?)
    case emptyOrBlockedResponse(status: String)
    case malformedJSON(rawTextPreview: String)
    case networkUnavailable
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Add your Gemini API key in Settings to use AI logging and OCR."
        case .invalidAPIKey:
            return "Your Gemini API key was rejected. Check or replace it in Settings."
        case .rateLimited(let seconds):
            if let s = seconds { return "Gemini rate limit reached. Try again in \(Int(ceil(s)))s." }
            return "Gemini rate limit reached. Try again in a moment."
        case .badRequest(let msg):
            return "Gemini request error: \(msg)"
        case .serverError:
            return "Gemini is temporarily busy. Tap Retry or enter macros manually."
        case .emptyOrBlockedResponse(let status):
            return "Gemini returned an incomplete response (\(status)). Tap Retry."
        case .malformedJSON:
            return "Couldn't read the structured AI response cleanly. Tap Retry."
        case .networkUnavailable:
            return "You're offline. Log manually, pick from Recents/Presets, or scan a cached barcode."
        case .timedOut:
            return "Request timed out on a slow connection. Tap Retry."
        }
    }
}

// MARK: - Structured Response Models (nonisolated Sendable Codable)

public nonisolated struct EstimatedFoodItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(name)-\(portionDescription)-\(calories)" }
    public let name: String
    public let portionDescription: String
    public let estimatedGrams: Double?
    public let calories: Int
    public let proteinGrams: Double
    public let carbsGrams: Double
    public let fatGrams: Double

    enum CodingKeys: String, CodingKey {
        case name
        case portionDescription = "portion_description"
        case estimatedGrams = "estimated_grams"
        case calories
        case proteinGrams = "protein_grams"
        case carbsGrams = "carbs_grams"
        case fatGrams = "fat_grams"
    }
}

public nonisolated struct FoodEstimationResponse: Codable, Sendable, Equatable {
    public let mealName: String
    public let items: [EstimatedFoodItem]
    public let totalCalories: Int
    public let totalProteinGrams: Double
    public let totalCarbsGrams: Double
    public let totalFatGrams: Double
    public let confidence: AIConfidence
    public let assumptions: [String]
    public let clarifyingHint: String?

    enum CodingKeys: String, CodingKey {
        case mealName = "meal_name"
        case items
        case totalCalories = "total_calories"
        case totalProteinGrams = "total_protein_grams"
        case totalCarbsGrams = "total_carbs_grams"
        case totalFatGrams = "total_fat_grams"
        case confidence
        case assumptions
        case clarifyingHint = "clarifying_hint"
    }

    /// Reconciles totals against item sum if LLM rounding drifted by > 2 kcal.
    public var reconciled: FoodEstimationResponse {
        guard !items.isEmpty else { return self }
        let sumCals = items.reduce(0) { $0 + $1.calories }
        let sumP = (items.reduce(0.0) { $0 + $1.proteinGrams } * 10).rounded() / 10
        let sumC = (items.reduce(0.0) { $0 + $1.carbsGrams } * 10).rounded() / 10
        let sumF = (items.reduce(0.0) { $0 + $1.fatGrams } * 10).rounded() / 10
        guard abs(sumCals - totalCalories) > 2 else { return self }
        return FoodEstimationResponse(
            mealName: mealName,
            items: items,
            totalCalories: sumCals,
            totalProteinGrams: sumP,
            totalCarbsGrams: sumC,
            totalFatGrams: sumF,
            confidence: confidence,
            assumptions: assumptions,
            clarifyingHint: clarifyingHint
        )
    }
}

public nonisolated struct MealRefinementResponse: Codable, Sendable, Equatable {
    public let assistantReply: String
    public let mealName: String
    public let items: [EstimatedFoodItem]
    public let totalCalories: Int
    public let totalProteinGrams: Double
    public let totalCarbsGrams: Double
    public let totalFatGrams: Double
    public let deltaCalories: Int
    public let deltaProteinGrams: Double
    public let deltaCarbsGrams: Double
    public let deltaFatGrams: Double
    public let confidence: AIConfidence
    public let assumptions: [String]

    enum CodingKeys: String, CodingKey {
        case assistantReply = "assistant_reply"
        case mealName = "meal_name"
        case items
        case totalCalories = "total_calories"
        case totalProteinGrams = "total_protein_grams"
        case totalCarbsGrams = "total_carbs_grams"
        case totalFatGrams = "total_fat_grams"
        case deltaCalories = "delta_calories"
        case deltaProteinGrams = "delta_protein_grams"
        case deltaCarbsGrams = "delta_carbs_grams"
        case deltaFatGrams = "delta_fat_grams"
        case confidence
        case assumptions
    }

    public func asEstimation(priorHint: String? = nil) -> FoodEstimationResponse {
        FoodEstimationResponse(
            mealName: mealName,
            items: items,
            totalCalories: totalCalories,
            totalProteinGrams: totalProteinGrams,
            totalCarbsGrams: totalCarbsGrams,
            totalFatGrams: totalFatGrams,
            confidence: confidence,
            assumptions: assumptions,
            clarifyingHint: priorHint
        ).reconciled
    }
}

public nonisolated struct LabelMacroBlock: Codable, Sendable, Equatable {
    public let calories: Int?
    public let proteinGrams: Double?
    public let carbsGrams: Double?
    public let fatGrams: Double?

    enum CodingKeys: String, CodingKey {
        case calories
        case proteinGrams = "protein_grams"
        case carbsGrams = "carbs_grams"
        case fatGrams = "fat_grams"
    }
}

public nonisolated struct NutritionLabelOCRResponse: Codable, Sendable, Equatable {
    public let isNutritionLabel: Bool
    public let productName: String?
    public let brand: String?
    public let servingSizeDescription: String?
    public let servingWeightGrams: Double?
    public let servingVolumeMl: Double?
    public let servingsPerContainer: Double?
    public let perServing: LabelMacroBlock
    public let per100g: LabelMacroBlock?
    public let confidence: AIConfidence
    public let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case isNutritionLabel = "is_nutrition_label"
        case productName = "product_name"
        case brand
        case servingSizeDescription = "serving_size_description"
        case servingWeightGrams = "serving_weight_grams"
        case servingVolumeMl = "serving_volume_ml"
        case servingsPerContainer = "servings_per_container"
        case perServing = "per_serving"
        case per100g = "per_100g"
        case confidence
        case warnings
    }
}

public nonisolated struct FitdaysOCRResponse: Codable, Sendable, Equatable {
    public let isFitdaysReport: Bool
    public let measuredAtISO8601: String?
    public let weightUnit: String?
    public let weight: Double?
    public let bmi: Double?
    public let bodyFatPercent: Double?
    public let muscleRatePercent: Double?
    public let fatFreeBodyWeight: Double?
    public let subcutaneousFatPercent: Double?
    public let visceralFat: Double?
    public let bodyWaterPercent: Double?
    public let skeletalMusclePercent: Double?
    public let muscleMass: Double?
    public let boneMass: Double?
    public let proteinPercent: Double?
    public let proteinMass: Double?
    public let fatMass: Double?
    public let bmrKcal: Int?
    public let metabolicAge: Int?
    public let bodyType: String?
    public let bodyScore: Double?
    public let heartRateBpm: Int?
    public let heartIndex: Double?
    public let standardWeight: Double?
    public let obesityDegreePercent: Double?
    public let confidence: AIConfidence
    public let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case isFitdaysReport = "is_fitdays_report"
        case measuredAtISO8601 = "measured_at_iso8601"
        case weightUnit = "weight_unit"
        case weight, bmi
        case bodyFatPercent = "body_fat_percent"
        case muscleRatePercent = "muscle_rate_percent"
        case fatFreeBodyWeight = "fat_free_body_weight"
        case subcutaneousFatPercent = "subcutaneous_fat_percent"
        case visceralFat = "visceral_fat"
        case bodyWaterPercent = "body_water_percent"
        case skeletalMusclePercent = "skeletal_muscle_percent"
        case muscleMass = "muscle_mass"
        case boneMass = "bone_mass"
        case proteinPercent = "protein_percent"
        case proteinMass = "protein_mass"
        case fatMass = "fat_mass"
        case bmrKcal = "bmr_kcal"
        case metabolicAge = "metabolic_age"
        case bodyType = "body_type"
        case bodyScore = "body_score"
        case heartRateBpm = "heart_rate_bpm"
        case heartIndex = "heart_index"
        case standardWeight = "standard_weight"
        case obesityDegreePercent = "obesity_degree_percent"
        case confidence, warnings
    }

    /// Converts mass values into canonical SI kilograms based on detected `weight_unit` (defaults to preferredUnit if absent).
    public func massInKg(_ rawValue: Double?, fallbackUnit: WeightUnit) -> Double? {
        guard let rawValue else { return nil }
        let unit: WeightUnit
        if let u = weightUnit?.lowercased() {
            unit = (u == "kg") ? .kg : .lb
        } else {
            unit = fallbackUnit
        }
        return unit.toKilograms(rawValue)
    }
}

public nonisolated struct RefinementTurn: Sendable, Equatable {
    public let role: String // "user" or "assistant"
    public let text: String
    public init(role: String, text: String) {
        self.role = role
        self.text = text
    }
}

// MARK: - Interactions API v1 Wire Models

public nonisolated struct InteractionResponseDTO: Decodable, Sendable {
    public let id: String?
    public let status: String
    public let steps: [InteractionStepDTO]?
    public let usage: InteractionUsageDTO?
    public let error: InteractionAPIErrorDTO?

    /// Mirrors official GenAI SDK `output_text`: joins consecutive trailing text blocks from final `model_output` steps.
    public var outputText: String? {
        guard let steps else { return nil }
        let trailingOutputs = steps.reversed().prefix { $0.type == "model_output" }.reversed()
        let texts = trailingOutputs
            .flatMap { $0.content ?? [] }
            .filter { $0.type == "text" }
            .compactMap(\.text)
        guard !texts.isEmpty else { return nil }
        return texts.joined()
    }
}

public nonisolated struct InteractionStepDTO: Decodable, Sendable {
    public let type: String
    public let content: [InteractionContentBlockDTO]?
}

public nonisolated struct InteractionContentBlockDTO: Decodable, Sendable {
    public let type: String
    public let text: String?
}

public nonisolated struct InteractionUsageDTO: Decodable, Sendable {
    public let totalTokens: Int?
    enum CodingKeys: String, CodingKey {
        case totalTokens = "total_tokens"
    }
}

public nonisolated struct InteractionAPIErrorDTO: Decodable, Sendable {
    public let code: String?
    public let message: String?
}

// MARK: - GeminiClient Actor (POST /v1/interactions, gemini-3.5-flash-lite, store: false)

public actor GeminiClient {
    public static let shared = GeminiClient()
    public static let modelID = "gemini-3.5-flash-lite"
    public static let endpointURL = URL(string: "https://generativelanguage.googleapis.com/v1/interactions")!

    private let session: URLSession
    private let keychain: KeychainHelper
    private let logger = Logger(subsystem: "com.zirkle.FuelAndForge", category: "GeminiAI")

    public init(session: URLSession? = nil, keychain: KeychainHelper = KeychainHelper()) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 25.0
            config.timeoutIntervalForResource = 40.0
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
        self.keychain = keychain
    }

    // MARK: - 0. Settings Connection Ping

    public func testConnection(overrideAPIKey: String? = nil) async throws -> Int {
        let secret: RedactedSecret
        if let overrideAPIKey, !overrideAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            secret = RedactedSecret(overrideAPIKey.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if let stored = try keychain.loadGeminiAPIKey() {
            secret = stored
        } else {
            throw GeminiClientError.missingAPIKey
        }

        let payload: [String: Any] = [
            "model": Self.modelID,
            "store": false,
            "input": "Reply with OK.",
            "generation_config": [
                "thinking_level": "minimal",
                "max_output_tokens": 8
            ]
        ]
        let response = try await sendInteraction(payload: payload, secret: secret)
        return response.usage?.totalTokens ?? 0
    }

    // MARK: - 1. Food Photo / Text / Voice Macro Estimation (store: false)

    public func estimateMeal(
        userText: String?,
        images: [PreparedImage] = []
    ) async throws -> FoodEstimationResponse {
        let secret = try requireKey()
        var inputBlocks: [[String: Any]] = []
        let promptText: String
        if let text = userText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            promptText = "Estimate the macros for this meal. User description: \(text)"
        } else {
            promptText = "Estimate the macros for the meal shown in this photo."
        }
        inputBlocks.append(["type": "text", "text": promptText])
        for img in images {
            inputBlocks.append([
                "type": "image",
                "mime_type": img.mimeType,
                "data": img.base64String,
                "resolution": img.geminiResolution
            ])
        }

        let decoded: FoodEstimationResponse = try await executeStructured(
            input: inputBlocks,
            systemInstruction: GeminiSchemas.foodEstimationPrompt,
            schema: GeminiSchemas.foodEstimationSchema,
            thinkingLevel: "low",
            maxOutputTokens: 2048,
            secret: secret
        )
        return decoded.reconciled
    }

    // MARK: - 2. Stateless Multi-Turn "Refine in Chat" (store: false, Zero Server Photo Retention)

    public func refineMeal(
        currentEstimate: FoodEstimationResponse,
        priorTurns: [RefinementTurn],
        userMessage: String,
        optionalImage: PreparedImage? = nil
    ) async throws -> MealRefinementResponse {
        let secret = try requireKey()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let priorJSON = (try? String(data: encoder.encode(currentEstimate), encoding: .utf8)) ?? "{}"

        let historyBlock = priorTurns.suffix(6).map { "\($0.role.uppercased()): \($0.text)" }.joined(separator: "\n")
        let combinedPrompt = """
        Current meal estimate JSON:
        \(priorJSON)

        \(historyBlock.isEmpty ? "" : "Recent conversation:\n\(historyBlock)\n")
        User refinement: \(userMessage)
        """

        var inputBlocks: [[String: Any]] = [["type": "text", "text": combinedPrompt]]
        if let img = optionalImage {
            inputBlocks.append([
                "type": "image",
                "mime_type": img.mimeType,
                "data": img.base64String,
                "resolution": img.geminiResolution
            ])
        }

        return try await executeStructured(
            input: inputBlocks,
            systemInstruction: GeminiSchemas.mealRefinementPrompt,
            schema: GeminiSchemas.mealRefinementSchema,
            thinkingLevel: "low",
            maxOutputTokens: 2048,
            secret: secret
        )
    }

    // MARK: - 3. Nutrition Facts Label OCR Fallback (store: false)

    public func parseNutritionLabel(images: [PreparedImage]) async throws -> NutritionLabelOCRResponse {
        let secret = try requireKey()
        var inputBlocks: [[String: Any]] = [
            ["type": "text", "text": "Extract the Nutrition Facts label macros (calories, protein, total carbs, total fat) and serving info from this photo."]
        ]
        for img in images {
            inputBlocks.append([
                "type": "image",
                "mime_type": img.mimeType,
                "data": img.base64String,
                "resolution": img.geminiResolution
            ])
        }

        return try await executeStructured(
            input: inputBlocks,
            systemInstruction: GeminiSchemas.nutritionLabelPrompt,
            schema: GeminiSchemas.nutritionLabelSchema,
            thinkingLevel: "minimal",
            maxOutputTokens: 1024,
            secret: secret
        )
    }

    // MARK: - 4. Fitdays 18+ Metric Body Composition Report OCR (store: false)

    public func parseFitdaysReport(images: [PreparedImage]) async throws -> FitdaysOCRResponse {
        let secret = try requireKey()
        let note = images.count > 1
            ? "Extract all visible Fitdays body composition metrics across these overlapping screenshot tiles of one report."
            : "Extract all visible Fitdays body composition metrics from this screenshot."
        var inputBlocks: [[String: Any]] = [["type": "text", "text": note]]
        for img in images {
            inputBlocks.append([
                "type": "image",
                "mime_type": img.mimeType,
                "data": img.base64String,
                "resolution": img.geminiResolution
            ])
        }

        return try await executeStructured(
            input: inputBlocks,
            systemInstruction: GeminiSchemas.fitdaysReportPrompt,
            schema: GeminiSchemas.fitdaysReportSchema,
            thinkingLevel: "minimal",
            maxOutputTokens: 1536,
            secret: secret
        )
    }

    // MARK: - Transport & Structured Decoding

    private func requireKey() throws -> RedactedSecret {
        guard let secret = try keychain.loadGeminiAPIKey() else {
            throw GeminiClientError.missingAPIKey
        }
        return secret
    }

    private func executeStructured<T: Decodable>(
        input: Any,
        systemInstruction: String,
        schema: [String: Any],
        thinkingLevel: String,
        maxOutputTokens: Int,
        secret: RedactedSecret
    ) async throws -> T {
        var tokenLimit = maxOutputTokens

        for attempt in 0..<2 {
            let payload: [String: Any] = [
                "model": Self.modelID,
                "store": false, // R-09: Privacy default — zero server retention of food/body photos
                "system_instruction": systemInstruction,
                "input": input,
                "generation_config": [
                    "thinking_level": thinkingLevel,
                    "max_output_tokens": tokenLimit
                ],
                "response_format": [
                    "type": "text",
                    "mime_type": "application/json",
                    "schema": schema
                ]
            ]

            let response = try await sendInteraction(payload: payload, secret: secret)
            // R-17: Verify status == "completed" before decoding
            if response.status == "incomplete" && attempt == 0 {
                tokenLimit = min(4096, tokenLimit * 2)
                continue
            }
            guard response.status == "completed" else {
                throw GeminiClientError.emptyOrBlockedResponse(status: response.status)
            }
            guard let rawText = response.outputText else {
                throw GeminiClientError.emptyOrBlockedResponse(status: response.status)
            }
            let cleaned = Self.stripCodeFences(rawText)
            if let data = cleaned.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(T.self, from: data) {
                return decoded
            }
            throw GeminiClientError.malformedJSON(rawTextPreview: String(cleaned.prefix(160)))
        }

        throw GeminiClientError.emptyOrBlockedResponse(status: "incomplete")
    }

    private func sendInteraction(
        payload: [String: Any],
        secret: RedactedSecret
    ) async throws -> InteractionResponseDTO {
        let bodyData = try JSONSerialization.data(withJSONObject: payload, options: [])
        var request = URLRequest(url: Self.endpointURL)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue(secret.exposeForHeader(), forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let start = Date()
        for attempt in 0..<2 {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw GeminiClientError.serverError(statusCode: 0, message: "No HTTP response")
                }
                let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
                logger.info("POST /v1/interactions HTTP \(http.statusCode) (\(elapsedMs)ms)")

                switch http.statusCode {
                case 200...299:
                    guard let decoded = try? JSONDecoder().decode(InteractionResponseDTO.self, from: data) else {
                        throw GeminiClientError.malformedJSON(rawTextPreview: String(decoding: data.prefix(160), as: UTF8.self))
                    }
                    return decoded

                case 401, 403:
                    let msg = Self.extractErrorMessage(from: data)
                    throw GeminiClientError.invalidAPIKey(statusCode: http.statusCode, message: msg)

                case 400:
                    let msg = Self.extractErrorMessage(from: data) ?? "Bad request"
                    if msg.localizedCaseInsensitiveContains("API_KEY_INVALID") || msg.localizedCaseInsensitiveContains("API key not valid") {
                        throw GeminiClientError.invalidAPIKey(statusCode: 400, message: msg)
                    }
                    throw GeminiClientError.badRequest(message: msg)

                case 429:
                    let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
                    if attempt == 0, let s = retryAfter, s <= 5.0 {
                        try? await Task.sleep(for: .seconds(s + Double.random(in: 0.1...0.4)))
                        continue
                    }
                    throw GeminiClientError.rateLimited(retryAfterSeconds: retryAfter)

                case 500...599:
                    if attempt == 0 {
                        try? await Task.sleep(for: .seconds(1.5 + Double.random(in: 0...0.5)))
                        continue
                    }
                    throw GeminiClientError.serverError(statusCode: http.statusCode, message: Self.extractErrorMessage(from: data))

                default:
                    throw GeminiClientError.serverError(statusCode: http.statusCode, message: Self.extractErrorMessage(from: data))
                }
            } catch let clientErr as GeminiClientError {
                throw clientErr
            } catch let urlErr as URLError {
                if urlErr.code == .timedOut { throw GeminiClientError.timedOut }
                if urlErr.code == .notConnectedToInternet || urlErr.code == .networkConnectionLost {
                    throw GeminiClientError.networkUnavailable
                }
                throw GeminiClientError.networkUnavailable
            } catch {
                throw GeminiClientError.networkUnavailable
            }
        }

        throw GeminiClientError.serverError(statusCode: 503, message: "Retries exhausted")
    }

    public nonisolated static func stripCodeFences(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```json") {
            s = String(s.dropFirst(7))
        } else if s.hasPrefix("```") {
            s = String(s.dropFirst(3))
        }
        if s.hasSuffix("```") {
            s = String(s.dropLast(3))
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func extractErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = json["message"] as? String {
                return msg
            }
        }
        return nil
    }
}

// MARK: - Constrained-Decoding Schemas & System Prompts (All 4 Flows)

private nonisolated enum GeminiSchemas {
    static let foodEstimationPrompt = """
    You are a precision sports nutrition analyst for Fuel & Forge.
    Analyze the user's meal from the photo and/or text description (including voice dictation).
    Rules:
    1. Track ONLY calories (kcal), protein (g), total carbohydrates (g), and fat (g). Never include micronutrients.
    2. Break composite meals into distinct food items (including visible sauces, dressings, oils, cheeses, and drinks).
    3. Return a practical best-guess immediately without asking blocking questions.
    4. List every key assumption in `assumptions` (e.g., cooking oil, portion weight, cut of meat).
    5. Ensure `total_calories`, `total_protein_grams`, `total_carbs_grams`, and `total_fat_grams` equal the sum of `items`.
    6. Round calories to whole integers and macro grams to 1 decimal place.
    7. Provide at most one concise `clarifying_hint` pointing to the biggest calorie uncertainty, or null if confidence is high.
    """

    static let mealRefinementPrompt = """
    You are refining a previous nutrition estimate for Fuel & Forge based on the user's correction.
    Rules:
    1. Modify ONLY the items/portions/prep methods affected by the user's feedback; keep other items unchanged.
    2. Track ONLY calories (kcal), protein (g), total carbs (g), and fat (g).
    3. Return the complete updated `items` array, updated totals (exact sum of `items`), and exact signed deltas (`new - previous`).
    4. Write a concise 1-2 sentence `assistant_reply` explaining what changed and the macro delta.
    5. Update `assumptions` to reflect the revised meal.
    """

    static let nutritionLabelPrompt = """
    You are a high-accuracy OCR parser for packaged food Nutrition Facts labels (US FDA, EU/UK, Canada, AU/NZ).
    Extract ONLY product identity, serving info, and the 4 core macros: Calories (kcal), Protein (g), Total Carbohydrate (g), and Total Fat (g). Ignore all micronutrients, fiber, sugars, and % Daily Values.
    Rules:
    1. If no readable nutrition label is present, set `is_nutrition_label` to false and return nulls with a warning.
    2. If energy is listed only in kJ, divide by 4.184, round to integer kcal, and note the conversion in `warnings`.
    3. Populate `per_serving` from the single-serving column and `per_100g` if printed. Never invent unreadable numbers.
    """

    static let fitdaysReportPrompt = """
    You are a precision OCR extractor for Fitdays smart scale body composition screenshots and reports.
    Rules:
    1. Set `is_fitdays_report` to false if the image is not a smart scale body composition screen/report.
    2. Extract ONLY values explicitly visible in the image. Never calculate or hallucinate missing metrics; return null for unseen fields.
    3. Report exact displayed numbers and detected mass unit in `weight_unit` ("lb" or "kg"). Convert st:lb to total lb and note in `warnings`.
    4. Map Fitdays labels carefully: Fat-free Body Weight -> `fat_free_body_weight`, Muscle Rate (%) -> `muscle_rate_percent`, Muscle Mass -> `muscle_mass`, Skeletal Muscle (%) -> `skeletal_muscle_percent`, Protein (%) -> `protein_percent`, Protein Mass -> `protein_mass`, Fat Mass -> `fat_mass`, Visceral Fat -> `visceral_fat`, BMR -> `bmr_kcal`, Metabolic/Body Age -> `metabolic_age`, Body Score -> `body_score`, Standard Weight -> `standard_weight`, Obesity Degree (%) -> `obesity_degree_percent`.
    5. If measurement date/time is visible, format `measured_at_iso8601` as "YYYY-MM-DDTHH:mm:ss" (or "YYYY-MM-DD"); else null.
    """

    private static let foodItemSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "name": ["type": "string"],
            "portion_description": ["type": "string"],
            "estimated_grams": ["type": ["number", "null"]],
            "calories": ["type": "integer"],
            "protein_grams": ["type": "number"],
            "carbs_grams": ["type": "number"],
            "fat_grams": ["type": "number"]
        ],
        "required": ["name", "portion_description", "estimated_grams", "calories", "protein_grams", "carbs_grams", "fat_grams"]
    ]

    static let foodEstimationSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "meal_name": ["type": "string"],
            "items": ["type": "array", "items": foodItemSchema],
            "total_calories": ["type": "integer"],
            "total_protein_grams": ["type": "number"],
            "total_carbs_grams": ["type": "number"],
            "total_fat_grams": ["type": "number"],
            "confidence": ["type": "string", "enum": ["high", "medium", "low"]],
            "assumptions": ["type": "array", "items": ["type": "string"]],
            "clarifying_hint": ["type": ["string", "null"]]
        ],
        "required": [
            "meal_name", "items", "total_calories", "total_protein_grams",
            "total_carbs_grams", "total_fat_grams", "confidence", "assumptions", "clarifying_hint"
        ]
    ]

    static let mealRefinementSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "assistant_reply": ["type": "string"],
            "meal_name": ["type": "string"],
            "items": ["type": "array", "items": foodItemSchema],
            "total_calories": ["type": "integer"],
            "total_protein_grams": ["type": "number"],
            "total_carbs_grams": ["type": "number"],
            "total_fat_grams": ["type": "number"],
            "delta_calories": ["type": "integer"],
            "delta_protein_grams": ["type": "number"],
            "delta_carbs_grams": ["type": "number"],
            "delta_fat_grams": ["type": "number"],
            "confidence": ["type": "string", "enum": ["high", "medium", "low"]],
            "assumptions": ["type": "array", "items": ["type": "string"]]
        ],
        "required": [
            "assistant_reply", "meal_name", "items", "total_calories", "total_protein_grams",
            "total_carbs_grams", "total_fat_grams", "delta_calories", "delta_protein_grams",
            "delta_carbs_grams", "delta_fat_grams", "confidence", "assumptions"
        ]
    ]

    private static let macroBlockSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "calories": ["type": ["integer", "null"]],
            "protein_grams": ["type": ["number", "null"]],
            "carbs_grams": ["type": ["number", "null"]],
            "fat_grams": ["type": ["number", "null"]]
        ],
        "required": ["calories", "protein_grams", "carbs_grams", "fat_grams"]
    ]

    static let nutritionLabelSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "is_nutrition_label": ["type": "boolean"],
            "product_name": ["type": ["string", "null"]],
            "brand": ["type": ["string", "null"]],
            "serving_size_description": ["type": ["string", "null"]],
            "serving_weight_grams": ["type": ["number", "null"]],
            "serving_volume_ml": ["type": ["number", "null"]],
            "servings_per_container": ["type": ["number", "null"]],
            "per_serving": macroBlockSchema,
            "per_100g": [
                "type": ["object", "null"],
                "additionalProperties": false,
                "properties": [
                    "calories": ["type": ["integer", "null"]],
                    "protein_grams": ["type": ["number", "null"]],
                    "carbs_grams": ["type": ["number", "null"]],
                    "fat_grams": ["type": ["number", "null"]]
                ],
                "required": ["calories", "protein_grams", "carbs_grams", "fat_grams"]
            ],
            "confidence": ["type": "string", "enum": ["high", "medium", "low"]],
            "warnings": ["type": "array", "items": ["type": "string"]]
        ],
        "required": [
            "is_nutrition_label", "product_name", "brand", "serving_size_description",
            "serving_weight_grams", "serving_volume_ml", "servings_per_container",
            "per_serving", "per_100g", "confidence", "warnings"
        ]
    ]

    static let fitdaysReportSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "properties": [
            "is_fitdays_report": ["type": "boolean"],
            "measured_at_iso8601": ["type": ["string", "null"]],
            "weight_unit": ["type": ["string", "null"]],
            "weight": ["type": ["number", "null"]],
            "bmi": ["type": ["number", "null"]],
            "body_fat_percent": ["type": ["number", "null"]],
            "muscle_rate_percent": ["type": ["number", "null"]],
            "fat_free_body_weight": ["type": ["number", "null"]],
            "subcutaneous_fat_percent": ["type": ["number", "null"]],
            "visceral_fat": ["type": ["number", "null"]],
            "body_water_percent": ["type": ["number", "null"]],
            "skeletal_muscle_percent": ["type": ["number", "null"]],
            "muscle_mass": ["type": ["number", "null"]],
            "bone_mass": ["type": ["number", "null"]],
            "protein_percent": ["type": ["number", "null"]],
            "protein_mass": ["type": ["number", "null"]],
            "fat_mass": ["type": ["number", "null"]],
            "bmr_kcal": ["type": ["integer", "null"]],
            "metabolic_age": ["type": ["integer", "null"]],
            "body_type": ["type": ["string", "null"]],
            "body_score": ["type": ["number", "null"]],
            "heart_rate_bpm": ["type": ["integer", "null"]],
            "heart_index": ["type": ["number", "null"]],
            "standard_weight": ["type": ["number", "null"]],
            "obesity_degree_percent": ["type": ["number", "null"]],
            "confidence": ["type": "string", "enum": ["high", "medium", "low"]],
            "warnings": ["type": "array", "items": ["type": "string"]]
        ],
        "required": [
            "is_fitdays_report", "measured_at_iso8601", "weight_unit", "weight", "bmi",
            "body_fat_percent", "muscle_rate_percent", "fat_free_body_weight",
            "subcutaneous_fat_percent", "visceral_fat", "body_water_percent",
            "skeletal_muscle_percent", "muscle_mass", "bone_mass", "protein_percent",
            "protein_mass", "fat_mass", "bmr_kcal", "metabolic_age", "body_type",
            "body_score", "heart_rate_bpm", "heart_index", "standard_weight",
            "obesity_degree_percent", "confidence", "warnings"
        ]
    ]
}
