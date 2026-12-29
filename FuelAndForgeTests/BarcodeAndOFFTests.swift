import Foundation
import Testing
@testable import FuelAndForge

@Suite("Barcode Normalization & Open Food Facts v2 Parser")
struct BarcodeAndOFFTests {
    @Test("GS1 Mod-10 validation and UPC-A / EAN-13 candidate ordering")
    func barcodeNormalization() {
        #expect(BarcodeNormalizer.isValidGS1Mod10("0036000291452"))
        #expect(!BarcodeNormalizer.isValidGS1Mod10("0036000291459"))

        let ean13 = BarcodeNormalizer.normalize("0036000291452", symbology: .ean13)
        #expect(ean13?.canonical == "0036000291452")
        #expect(ean13?.lookupOrder == ["0036000291452", "036000291452"])

        let upca = BarcodeNormalizer.normalize("036000291452", symbology: .manual)
        #expect(upca?.canonical == "0036000291452")
        #expect(upca?.lookupOrder == ["0036000291452", "036000291452"])
    }

    @Test("OFF HTTP 200 with status == 0 returns .notFound")
    func offStatusZeroHandled() {
        let json = #"{"code":"0049000042566","status":0,"status_verbose":"product not found"}"#
        let outcome = OpenFoodFactsClient.parseProductJSON(data: Data(json.utf8), canonicalBarcode: "0049000042566")
        #expect(outcome == .notFound(barcode: "0049000042566"))
    }

    @Test("kJ-only energy converts via / 4.184 and stringified decimals decode cleanly")
    func offKJConversionAndFlexibleDouble() {
        let json = """
        {
          "status": 1,
          "product": {
            "product_name_en": "Greek Yogurt",
            "brands": "Fage",
            "nutriments": {
              "energy-kj_100g": "418.4",
              "proteins_100g": "10,0",
              "carbohydrates_100g": 4,
              "fat_100g": "0"
            }
          }
        }
        """
        let outcome = OpenFoodFactsClient.parseProductJSON(data: Data(json.utf8), canonicalBarcode: "0000000000000")
        guard case .found(let product) = outcome else {
            Issue.record("Expected .found")
            return
        }
        #expect(product.defaultMode == .grams(defaultAmount: 100.0))
        #expect(abs((product.per100g?.calories ?? 0) - 100.0) < 0.5)
        #expect(product.per100g?.proteinGrams == 10.0)
        #expect(product.qualityFlags.contains(.servingSizeMissing))
    }

    @Test("Swapped per-100g copied into per-serving fires .servingVs100gMismatch (R-13)")
    func offServingVs100gMismatch() {
        let json = """
        {
          "status": 1,
          "product": {
            "product_name": "Protein Bar",
            "serving_quantity": 30,
            "serving_quantity_unit": "g",
            "nutriments": {
              "energy-kcal_100g": 500,
              "proteins_100g": 30,
              "carbohydrates_100g": 40,
              "fat_100g": 24,
              "energy-kcal_serving": 500,
              "proteins_serving": 30,
              "carbohydrates_serving": 40,
              "fat_serving": 24
            }
          }
        }
        """
        let outcome = OpenFoodFactsClient.parseProductJSON(data: Data(json.utf8), canonicalBarcode: "0000000000000")
        guard case .found(let product) = outcome else {
            Issue.record("Expected .found with warning flag")
            return
        }
        #expect(product.qualityFlags.contains(.servingVs100gMismatch))
    }
}
