import Foundation

public nonisolated enum BarcodeSymbology: String, Sendable, Equatable {
    case ean13
    case ean8
    case upce
    case code128
    case manual
}

public nonisolated struct NormalizedBarcode: Sendable, Equatable {
    /// Canonical storage key (13-digit EAN-13 for UPC-A/EAN-13/expanded UPC-E; 8-digit for EAN-8).
    public let canonical: String
    /// Ordered candidate codes to query against Open Food Facts.
    public let lookupOrder: [String]
}

public nonisolated enum BarcodeNormalizer {
    public static func normalize(_ raw: String, symbology: BarcodeSymbology) -> NormalizedBarcode? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if symbology == .code128 {
            return NormalizedBarcode(canonical: trimmed, lookupOrder: [trimmed])
        }

        let digits = trimmed.filter { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return nil }

        switch symbology {
        case .ean8:
            guard digits.count == 8, isValidGS1Mod10(digits) else { return nil }
            return NormalizedBarcode(canonical: digits, lookupOrder: [digits])

        case .upce:
            if let expandedUPCA = expandUPCE(digits), isValidGS1Mod10(expandedUPCA) {
                let ean13 = "0" + expandedUPCA
                return NormalizedBarcode(canonical: ean13, lookupOrder: [ean13, expandedUPCA, digits])
            }
            guard digits.count == 8, isValidGS1Mod10(digits) else { return nil }
            return NormalizedBarcode(canonical: digits, lookupOrder: [digits])

        case .ean13:
            if digits.count == 13, isValidGS1Mod10(digits) {
                if digits.hasPrefix("0") {
                    let upca12 = String(digits.dropFirst())
                    return NormalizedBarcode(canonical: digits, lookupOrder: [digits, upca12])
                }
                return NormalizedBarcode(canonical: digits, lookupOrder: [digits])
            }
            if digits.count == 12, isValidGS1Mod10(digits) {
                let ean13 = "0" + digits
                return NormalizedBarcode(canonical: ean13, lookupOrder: [ean13, digits])
            }
            return nil

        case .manual:
            if digits.count == 13, isValidGS1Mod10(digits) {
                let order = digits.hasPrefix("0") ? [digits, String(digits.dropFirst())] : [digits]
                return NormalizedBarcode(canonical: digits, lookupOrder: order)
            }
            if digits.count == 12, isValidGS1Mod10(digits) {
                let ean13 = "0" + digits
                return NormalizedBarcode(canonical: ean13, lookupOrder: [ean13, digits])
            }
            if digits.count == 8, isValidGS1Mod10(digits) {
                if let expanded = expandUPCE(digits), isValidGS1Mod10(expanded) {
                    let ean13 = "0" + expanded
                    return NormalizedBarcode(canonical: ean13, lookupOrder: [ean13, expanded, digits])
                }
                return NormalizedBarcode(canonical: digits, lookupOrder: [digits])
            }
            // Allow arbitrary typed barcode codes >= 6 chars if user manually enters a store code
            guard trimmed.count >= 6 else { return nil }
            return NormalizedBarcode(canonical: trimmed, lookupOrder: [trimmed])

        case .code128:
            return NormalizedBarcode(canonical: trimmed, lookupOrder: [trimmed])
        }
    }

    /// Validates GS1 Mod-10 check digit for EAN-8, UPC-A (12), and EAN-13 (13).
    public static func isValidGS1Mod10(_ digits: String) -> Bool {
        let nums = digits.compactMap { Int(String($0)) }
        guard nums.count == digits.count, [8, 12, 13, 14].contains(nums.count) else { return false }
        let checkDigit = nums[nums.count - 1]
        var sum = 0
        for (offsetFromRight, value) in nums.dropLast().reversed().enumerated() {
            let weight = (offsetFromRight % 2 == 0) ? 3 : 1
            sum += value * weight
        }
        let expected = (10 - (sum % 10)) % 10
        return expected == checkDigit
    }

    /// Expands 8-digit UPC-E (`numberSystem + 6 payload digits + checkDigit`) to 12-digit UPC-A.
    public static func expandUPCE(_ digits: String) -> String? {
        guard digits.count == 8 else { return nil }
        let chars = Array(digits)
        let ns = chars[0]
        guard ns == "0" || ns == "1" else { return nil }
        let d1 = chars[1], d2 = chars[2], d3 = chars[3], d4 = chars[4], d5 = chars[5], d6 = chars[6]
        let check = chars[7]

        let manufacturer: String
        let product: String
        switch d6 {
        case "0", "1", "2":
            manufacturer = String([d1, d2, d6, "0", "0"])
            product = String(["0", "0", d3, d4, d5])
        case "3":
            manufacturer = String([d1, d2, d3, "0", "0"])
            product = String(["0", "0", "0", d4, d5])
        case "4":
            manufacturer = String([d1, d2, d3, d4, "0"])
            product = String(["0", "0", "0", "0", d5])
        default:
            manufacturer = String([d1, d2, d3, d4, d5])
            product = String(["0", "0", "0", "0", d6])
        }
        return "\(ns)\(manufacturer)\(product)\(check)"
    }
}
