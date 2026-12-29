import Foundation

public nonisolated enum MacroKind: String, Sendable, CaseIterable {
    case calories, protein, carbs, fat
}

public nonisolated enum NutritionQualityFlag: Sendable, Equatable {
    case missingMacros([MacroKind])
    case macroCalorieMismatch(reported: Int, expected: Int)
    case impossiblePer100gTotal
    case possibleKJAsKcal
    case servingVs100gMismatch
    case servingSizeMissing
}

public nonisolated struct MacroSnapshot: Sendable, Equatable {
    public let calories: Double?
    public let proteinGrams: Double?
    public let carbsGrams: Double?
    public let fatGrams: Double?

    public init(calories: Double?, proteinGrams: Double?, carbsGrams: Double?, fatGrams: Double?) {
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.carbsGrams = carbsGrams
        self.fatGrams = fatGrams
    }

    public var isComplete: Bool {
        calories != nil && proteinGrams != nil && carbsGrams != nil && fatGrams != nil
    }

    public var hasAnyValue: Bool {
        calories != nil || proteinGrams != nil || carbsGrams != nil || fatGrams != nil
    }
}

public nonisolated struct NormalizedOFFProduct: Sendable, Equatable {
    public nonisolated enum ServingInputMode: Sendable, Equatable {
        case servings(defaultCount: Double)
        case grams(defaultAmount: Double)
    }

    public let canonicalBarcode: String
    public let displayName: String
    public let brand: String?
    public let servingDescription: String?
    public let servingQuantityGrams: Double?
    public let servingUnit: String
    public let per100g: MacroSnapshot?
    public let perServing: MacroSnapshot?
    public let defaultMode: ServingInputMode
    public let qualityFlags: [NutritionQualityFlag]

    public var isComplete: Bool {
        switch defaultMode {
        case .servings: return perServing?.isComplete ?? false
        case .grams: return per100g?.isComplete ?? false
        }
    }
}

public nonisolated enum BarcodeLookupOutcome: Sendable, Equatable {
    case found(NormalizedOFFProduct)
    case incomplete(NormalizedOFFProduct)
    case notFound(barcode: String)
    case rateLimited(retryAfterSeconds: TimeInterval?)
    case serviceUnavailable
    case offline
    case invalidBarcode
}

// MARK: - Defensive FlexibleDouble Decoder

public nonisolated struct FlexibleDouble: Decodable, Sendable {
    public let value: Double?

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self.value = nil
            return
        }
        if let d = try? container.decode(Double.self) {
            self.value = d.isFinite ? d : nil
            return
        }
        if let i = try? container.decode(Int.self) {
            self.value = Double(i)
            return
        }
        if let s = try? container.decode(String.self) {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: ".")
            self.value = Double(cleaned)
            return
        }
        self.value = nil
    }
}

// MARK: - Raw OFF API v2 DTOs

private nonisolated struct OFFResponseDTO: Decodable, Sendable {
    let code: String?
    let status: Int?
    let product: OFFProductDTO?
}

private nonisolated struct OFFProductDTO: Decodable, Sendable {
    let productName: String?
    let productNameEn: String?
    let brands: String?
    let servingSize: String?
    let servingQuantity: FlexibleDouble?
    let servingQuantityUnit: String?
    let nutriments: OFFNutrimentsDTO?

    enum CodingKeys: String, CodingKey {
        case productName = "product_name"
        case productNameEn = "product_name_en"
        case brands
        case servingSize = "serving_size"
        case servingQuantity = "serving_quantity"
        case servingQuantityUnit = "serving_quantity_unit"
        case nutriments
    }
}

private nonisolated struct OFFNutrimentsDTO: Decodable, Sendable {
    let energyKcal100g: FlexibleDouble?
    let energyKj100g: FlexibleDouble?
    let energy100g: FlexibleDouble?
    let energyKcalServing: FlexibleDouble?
    let energyKjServing: FlexibleDouble?
    let energyServing: FlexibleDouble?
    let energyUnit: String?

    let proteins100g: FlexibleDouble?
    let carbs100g: FlexibleDouble?
    let fat100g: FlexibleDouble?

    let proteinsServing: FlexibleDouble?
    let carbsServing: FlexibleDouble?
    let fatServing: FlexibleDouble?

    enum CodingKeys: String, CodingKey {
        case energyKcal100g = "energy-kcal_100g"
        case energyKj100g = "energy-kj_100g"
        case energy100g = "energy_100g"
        case energyKcalServing = "energy-kcal_serving"
        case energyKjServing = "energy-kj_serving"
        case energyServing = "energy_serving"
        case energyUnit = "energy_unit"
        case proteins100g = "proteins_100g"
        case carbs100g = "carbohydrates_100g"
        case fat100g = "fat_100g"
        case proteinsServing = "proteins_serving"
        case carbsServing = "carbohydrates_serving"
        case fatServing = "fat_serving"
    }
}

// MARK: - OpenFoodFactsClient Actor

public actor OpenFoodFactsClient {
    public static let shared = OpenFoodFactsClient()

    private let session: URLSession
    private let userAgent: String
    private var cache: [String: (outcome: BarcodeLookupOutcome, fetchedAt: Date)] = [:]
    private let foundCacheTTL: TimeInterval = 24 * 60 * 60
    private let notFoundCacheTTL: TimeInterval = 5 * 60 // R-07: short 5-minute TTL for misses

    private static let requestedFields = [
        "code", "product_name", "product_name_en", "brands", "quantity",
        "serving_size", "serving_quantity", "serving_quantity_unit",
        "product_quantity", "product_quantity_unit", "nutrition_data_per",
        "nutriments"
    ].joined(separator: ",")

    public init(session: URLSession? = nil, appVersion: String? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 8.0
            config.timeoutIntervalForResource = 15.0
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
        let ver = appVersion ?? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
        self.userAgent = "FuelAndForge/\(ver) (iOS; https://github.com/ashzirkle/FuelAndForge)"
    }

    public func invalidateCache(for canonicalBarcode: String) {
        cache.removeValue(forKey: canonicalBarcode)
    }

    public func lookup(rawCode: String, symbology: BarcodeSymbology) async -> BarcodeLookupOutcome {
        guard let normalized = BarcodeNormalizer.normalize(rawCode, symbology: symbology) else {
            return .invalidBarcode
        }

        if let cached = cache[normalized.canonical] {
            let ttl: TimeInterval
            switch cached.outcome {
            case .notFound: ttl = notFoundCacheTTL
            default: ttl = foundCacheTTL
            }
            if Date().timeIntervalSince(cached.fetchedAt) < ttl {
                return cached.outcome
            }
        }

        var lastOutcome: BarcodeLookupOutcome = .notFound(barcode: normalized.canonical)
        for candidate in normalized.lookupOrder {
            let outcome = await fetchSingle(code: candidate, canonical: normalized.canonical)
            switch outcome {
            case .found, .incomplete:
                cache[normalized.canonical] = (outcome, Date())
                return outcome
            case .notFound:
                lastOutcome = outcome
                continue
            case .rateLimited, .serviceUnavailable, .offline, .invalidBarcode:
                return outcome
            }
        }
        cache[normalized.canonical] = (lastOutcome, Date())
        return lastOutcome
    }

    private func fetchSingle(code: String, canonical: String) async -> BarcodeLookupOutcome {
        guard let encodedCode = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              var components = URLComponents(string: "https://world.openfoodfacts.org/api/v2/product/\(encodedCode).json") else {
            return .invalidBarcode
        }
        components.queryItems = [URLQueryItem(name: "fields", value: Self.requestedFields)]
        guard let url = components.url else { return .invalidBarcode }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        for attempt in 0..<2 {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { return .serviceUnavailable }

                if http.statusCode == 404 {
                    return .notFound(barcode: canonical)
                }
                if http.statusCode == 429 {
                    let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
                    return .rateLimited(retryAfterSeconds: retryAfter)
                }
                if (500...599).contains(http.statusCode) {
                    if attempt == 0 {
                        let jitter = Double.random(in: 0...0.4)
                        try? await Task.sleep(for: .seconds(1.2 + jitter))
                        continue
                    }
                    return .serviceUnavailable
                }
                guard http.statusCode == 200 else {
                    return .serviceUnavailable
                }
                return Self.parseProductJSON(data: data, canonicalBarcode: canonical)
            } catch let urlErr as URLError {
                if urlErr.code == .notConnectedToInternet || urlErr.code == .networkConnectionLost || urlErr.code == .timedOut {
                    return .offline
                }
                return .serviceUnavailable
            } catch {
                return .serviceUnavailable
            }
        }
        return .serviceUnavailable
    }

    // MARK: - Pure Parser (Exposed for Unit Tests)

    public nonisolated static func parseProductJSON(data: Data, canonicalBarcode: String) -> BarcodeLookupOutcome {
        guard let decoded = try? JSONDecoder().decode(OFFResponseDTO.self, from: data) else {
            return .notFound(barcode: canonicalBarcode)
        }
        // Critical OFF rule: HTTP 200 can still carry status == 0 ("product not found")
        guard decoded.status == 1, let product = decoded.product else {
            return .notFound(barcode: canonicalBarcode)
        }

        let nameCandidate = [product.productNameEn, product.productName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let displayName = nameCandidate ?? "Unnamed Product"
        let brand = product.brands?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

        let servingInfo = parseServingQuantity(
            qty: product.servingQuantity?.value,
            unit: product.servingQuantityUnit,
            servingSizeText: product.servingSize
        )

        let n = product.nutriments
        let per100g = buildSnapshot(
            kcal: n?.energyKcal100g?.value,
            kj: n?.energyKj100g?.value,
            energy: n?.energy100g?.value,
            energyUnit: n?.energyUnit,
            p: n?.proteins100g?.value,
            c: n?.carbs100g?.value,
            f: n?.fat100g?.value
        )

        var perServing = buildSnapshot(
            kcal: n?.energyKcalServing?.value,
            kj: n?.energyKjServing?.value,
            energy: n?.energyServing?.value,
            energyUnit: n?.energyUnit,
            p: n?.proteinsServing?.value,
            c: n?.carbsServing?.value,
            f: n?.fatServing?.value
        )

        // If _serving is missing/partial but per100g + servingQuantityGrams exist, compute perServing
        if (perServing == nil || !(perServing?.isComplete ?? false)),
           let base = per100g, base.isComplete,
           let grams = servingInfo.grams, grams > 0 {
            let factor = grams / 100.0
            perServing = MacroSnapshot(
                calories: base.calories.map { ($0 * factor).rounded() },
                proteinGrams: base.proteinGrams.map { ($0 * factor * 10).rounded() / 10 },
                carbsGrams: base.carbsGrams.map { ($0 * factor * 10).rounded() / 10 },
                fatGrams: base.fatGrams.map { ($0 * factor * 10).rounded() / 10 }
            )
        }

        var flags: [NutritionQualityFlag] = []
        let defaultMode: NormalizedOFFProduct.ServingInputMode
        let activeSnapshot: MacroSnapshot?

        if let s = perServing, s.hasAnyValue {
            defaultMode = .servings(defaultCount: 1.0)
            activeSnapshot = s
        } else if let g = per100g, g.hasAnyValue {
            defaultMode = .grams(defaultAmount: 100.0)
            activeSnapshot = g
            flags.append(.servingSizeMissing)
        } else {
            defaultMode = .grams(defaultAmount: 100.0)
            activeSnapshot = nil
            flags.append(.missingMacros(MacroKind.allCases))
        }

        // Check missing macros on active basis
        if let active = activeSnapshot {
            var missing: [MacroKind] = []
            if active.calories == nil { missing.append(.calories) }
            if active.proteinGrams == nil { missing.append(.protein) }
            if active.carbsGrams == nil { missing.append(.carbs) }
            if active.fatGrams == nil { missing.append(.fat) }
            if !missing.isEmpty {
                flags.append(.missingMacros(missing))
            } else if let kcal = active.calories,
                      let p = active.proteinGrams,
                      let c = active.carbsGrams,
                      let f = active.fatGrams {
                let expected = (p * 4.0) + (c * 4.0) + (f * 9.0)
                let delta = abs(kcal - expected)
                let threshold = max(25.0, 0.20 * max(kcal, expected))
                if delta > threshold {
                    flags.append(.macroCalorieMismatch(reported: Int(kcal.rounded()), expected: Int(expected.rounded())))
                }
            }
        }

        // Per-100g sanity checks
        if let base = per100g {
            if let kcal100 = base.calories, kcal100 > 950.0 {
                flags.append(.possibleKJAsKcal)
            }
            if let p = base.proteinGrams, let c = base.carbsGrams, let f = base.fatGrams,
               (p + c + f) > 105.0 {
                flags.append(.impossiblePer100gTotal)
            }
        }

        // R-13: Detect crowdsourced per-100g verbatim copied into per-serving
        if let sKcal = perServing?.calories,
           let gKcal = per100g?.calories,
           let grams = servingInfo.grams, grams > 0 {
            let expectedServingKcal = gKcal * (grams / 100.0)
            if abs(sKcal - expectedServingKcal) > max(20.0, 0.25 * max(expectedServingKcal, 1.0)) {
                flags.append(.servingVs100gMismatch)
            }
        }

        let normalized = NormalizedOFFProduct(
            canonicalBarcode: canonicalBarcode,
            displayName: displayName,
            brand: brand,
            servingDescription: product.servingSize?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            servingQuantityGrams: servingInfo.grams,
            servingUnit: servingInfo.unit,
            per100g: per100g,
            perServing: perServing,
            defaultMode: defaultMode,
            qualityFlags: flags
        )

        if normalized.isComplete {
            return .found(normalized)
        } else {
            return .incomplete(normalized)
        }
    }

    private nonisolated static func buildSnapshot(
        kcal: Double?,
        kj: Double?,
        energy: Double?,
        energyUnit: String?,
        p: Double?,
        c: Double?,
        f: Double?
    ) -> MacroSnapshot? {
        let resolvedKcal: Double?
        if let kcal, kcal >= 0 {
            resolvedKcal = kcal
        } else if let kj, kj >= 0 {
            resolvedKcal = kj / 4.184
        } else if let energy, energy >= 0 {
            if energyUnit?.lowercased() == "kcal" {
                resolvedKcal = energy
            } else {
                resolvedKcal = energy / 4.184
            }
        } else {
            resolvedKcal = nil
        }

        let snap = MacroSnapshot(
            calories: resolvedKcal.map { max(0, $0) },
            proteinGrams: p.map { max(0, $0) },
            carbsGrams: c.map { max(0, $0) },
            fatGrams: f.map { max(0, $0) }
        )
        return snap.hasAnyValue ? snap : nil
    }

    private nonisolated static func parseServingQuantity(
        qty: Double?,
        unit: String?,
        servingSizeText: String?
    ) -> (grams: Double?, unit: String) {
        if let qty, qty > 0 {
            let u = (unit ?? "g").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if u == "oz" { return (qty * 28.3495, "g") }
            if u == "ml" { return (qty, "ml") }
            return (qty, "g")
        }
        guard let text = servingSizeText else { return (nil, "g") }
        let pattern = #"(\d+(?:\.\d+)?)\s*(g|ml|fl\s*oz|oz)\b"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let numRange = Range(match.range(at: 1), in: text),
           let unitRange = Range(match.range(at: 2), in: text),
           let num = Double(text[numRange]) {
            let u = text[unitRange].lowercased().replacingOccurrences(of: " ", with: "")
            if u == "floz" { return (num * 29.5735, "ml") }
            if u == "oz" { return (num * 28.3495, "g") }
            if u == "ml" { return (num, "ml") }
            return (num, "g")
        }
        return (nil, "g")
    }
}

private extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
