import Foundation
import os

struct OpenFoodFactsProduct {
    let barcode: String
    let name: String
    let brand: String?
    let calories: Int
    let nutrientValues: [String: Int]
    let servingAmount: Double
    let servingUnit: String
    let servingDescription: String?
    let imageURL: URL?
}

struct OpenFoodFactsServingParser {
    private static let unitPattern = [
        "fl\\s*oz",
        "fluid\\s+ounces?",
        "g",
        "gram(?:s)?",
        "grms",
        "mg",
        "kg",
        "oz",
        "ounce(?:s)?",
        "ml",
        "milliliter(?:s)?",
        "l",
        "liter(?:s)?",
        "cup(?:s)?",
        "tbsp",
        "tablespoon(?:s)?",
        "tsp",
        "teaspoon(?:s)?",
        "piece(?:s)?",
        "slice(?:s)?",
        "bar(?:s)?",
        "container(?:s)?",
        "packet(?:s)?",
        "scoop(?:s)?",
        "serving(?:s)?"
    ].joined(separator: "|")

    struct ParsedServing {
        let amount: Double
        let unit: String
    }

    static func normalizedServingAmount(quantity: Double?, servingSize: String?) -> Double {
        if let quantity, quantity > 0 {
            return quantity
        }
        return parsedServing(from: servingSize, matchingAmount: nil)?.amount ?? 1.0
    }

    static func normalizedServingUnit(quantityUnit: String?, servingSize: String?, amount: Double) -> String {
        let trimmedUnit = quantityUnit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedUnit.isEmpty {
            return normalizedUnit(trimmedUnit)
        }
        return parsedServing(from: servingSize, matchingAmount: amount)?.unit ?? "serving"
    }

    static func parsedServing(from servingSize: String?, matchingAmount: Double?) -> ParsedServing? {
        let text = servingSize?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return nil }

        let matches = servingMatches(in: text)
        guard !matches.isEmpty else { return nil }

        if let matchingAmount,
           let exactMatch = matches.first(where: { abs($0.amount - matchingAmount) < 0.001 && isExplicitMeasurementUnit($0.unit) }) {
            return exactMatch
        }

        if let explicitMatch = matches.first(where: { isExplicitMeasurementUnit($0.unit) }) {
            return explicitMatch
        }

        if let matchingAmount,
           let exactMatch = matches.first(where: { abs($0.amount - matchingAmount) < 0.001 }) {
            return exactMatch
        }

        return matches.first
    }

    private static func servingMatches(in text: String) -> [ParsedServing] {
        let pattern = #"(?i)(\d+(?:[.,]\d+)?|\d+/\d+)\s*(\#(unitPattern))\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let amountRange = Range(match.range(at: 1), in: text),
                  let unitRange = Range(match.range(at: 2), in: text),
                  let amount = parsedAmount(String(text[amountRange])) else {
                return nil
            }
            return ParsedServing(amount: amount, unit: normalizedUnit(String(text[unitRange])))
        }
    }

    private static func parsedAmount(_ raw: String) -> Double? {
        let normalized = raw.replacingOccurrences(of: ",", with: ".")
        if normalized.contains("/") {
            let parts = normalized.split(separator: "/").compactMap { Double($0) }
            guard parts.count == 2, parts[1] != 0 else { return nil }
            return parts[0] / parts[1]
        }
        return Double(normalized)
    }

    private static func normalizedUnit(_ raw: String) -> String {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"[\s]+"#, with: " ", options: .regularExpression)

        switch normalized {
        case "gram", "grams", "grms":
            return "g"
        case "ounce", "ounces":
            return "oz"
        case "floz", "fl oz":
            return "fl oz"
        case "fluid ounce", "fluid ounces":
            return "fl oz"
        case "milliliter", "milliliters":
            return "ml"
        case "liter", "liters":
            return "l"
        case "tablespoon", "tablespoons":
            return "tbsp"
        case "teaspoon", "teaspoons":
            return "tsp"
        default:
            return normalized.replacingOccurrences(of: " ", with: "")
        }
    }

    private static func isExplicitMeasurementUnit(_ unit: String) -> Bool {
        [
            "g", "mg", "kg",
            "oz", "fl oz",
            "ml", "l",
            "cup", "cups",
            "tbsp", "tsp"
        ].contains(unit)
    }
}

enum OpenFoodFactsError: LocalizedError {
    case invalidBarcode
    case invalidURL
    case networkFailure
    case fetchFailed(statusCode: Int)
    case invalidPayload
    case productNotFound
    case productMissingNutrition

    var errorDescription: String? {
        switch self {
        case .invalidBarcode:
            return "That barcode isn't valid."
        case .invalidURL:
            return "Could not build the barcode lookup URL."
        case .networkFailure:
            return "Couldn't connect. Check your internet."
        case .fetchFailed:
            return "The lookup didn't work. Try again."
        case .invalidPayload:
            return "The lookup didn't work. Try again."
        case .productNotFound:
            return "That product wasn't found."
        case .productMissingNutrition:
            return "No nutrition is listed for that product."
        }
    }
}

actor OpenFoodFactsService {
    private let userAgent = "CalorieTracker/1.0 (micahbb05@icloud.com)"
    private let logger = Logger(subsystem: "CalorieTracker", category: "OpenFoodFacts")

    private struct CacheEntry {
        let product: OpenFoodFactsProduct
        let cachedAt: Date
    }

    private let cacheTTL: TimeInterval = 12 * 60 * 60 // 12 hours
    private var cacheByBarcode: [String: CacheEntry] = [:]
    private var inFlightByBarcode: [String: Task<OpenFoodFactsProduct, Error>] = [:]

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)
    }

    struct DynamicNutriments: Decodable {
        struct DynamicCodingKeys: CodingKey {
            let stringValue: String
            init?(stringValue: String) { self.stringValue = stringValue }
            let intValue: Int? = nil
            init?(intValue: Int) { return nil }
        }

        let values: [String: Double]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicCodingKeys.self)
            var values: [String: Double] = [:]

            for key in container.allKeys {
                if let value = try? container.decode(Double.self, forKey: key) {
                    values[key.stringValue] = value
                } else if let intValue = try? container.decode(Int.self, forKey: key) {
                    values[key.stringValue] = Double(intValue)
                } else if let stringValue = try? container.decode(String.self, forKey: key),
                          let numeric = Double(stringValue) {
                    values[key.stringValue] = numeric
                }
            }

            self.values = values
        }
    }

    struct OFFProduct: Decodable {
        let code: String?
        let productName: String?
        let genericName: String?
        let brands: String?
        let nutriments: DynamicNutriments?
        let servingQuantity: Double?
        let servingQuantityUnit: String?
        let servingSize: String?
        let imageFrontSmallURL: String?
        let imageFrontURL: String?

        enum CodingKeys: String, CodingKey {
            case code
            case productName = "product_name"
            case genericName = "generic_name"
            case brands
            case nutriments
            case servingQuantity = "serving_quantity"
            case servingQuantityUnit = "serving_quantity_unit"
            case servingSize = "serving_size"
            case imageFrontSmallURL = "image_front_small_url"
            case imageFrontURL = "image_front_url"
        }
    }

    private struct ProductResponse: Decodable {
        let code: String?
        let status: Int?
        let product: OFFProduct?
    }

    func fetchProduct(for barcode: String) async throws -> OpenFoodFactsProduct {
        let normalizedBarcode = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedBarcode.isEmpty else {
            throw OpenFoodFactsError.invalidBarcode
        }

        let now = Date()
        if let cached = cacheByBarcode[normalizedBarcode], now.timeIntervalSince(cached.cachedAt) < cacheTTL {
            logger.debug("cache hit barcode=\(normalizedBarcode, privacy: .public)")
            return cached.product
        }

        if let existing = inFlightByBarcode[normalizedBarcode] {
            logger.debug("dedupe in-flight barcode=\(normalizedBarcode, privacy: .public)")
            return try await existing.value
        }

        let task = Task<OpenFoodFactsProduct, Error> { [userAgent, session, logger] in
            let clock = ContinuousClock()
            let start = clock.now
            func durationMs(_ duration: Duration) -> Int64 {
                let components = duration.components
                let msFromSeconds = Int64(components.seconds) * 1_000
                let msFromAttoseconds = Int64(components.attoseconds / 1_000_000_000_000_000)
                return msFromSeconds + msFromAttoseconds
            }
            defer {
                let ms = durationMs(start.duration(to: clock.now))
                logger.debug("fetch complete barcode=\(normalizedBarcode, privacy: .public) elapsed_ms=\(ms, privacy: .public)")
            }

            try Task.checkCancellation()

            let fields = [
                "code",
                "product_name",
                "generic_name",
                "brands",
                "serving_quantity",
                "serving_quantity_unit",
                "serving_size",
                "image_front_small_url",
                "image_front_url",
                "nutriments"
            ].joined(separator: ",")

            guard var components = URLComponents(string: "https://world.openfoodfacts.org/api/v2/product/\(normalizedBarcode)") else {
                throw OpenFoodFactsError.invalidURL
            }
            components.queryItems = [
                URLQueryItem(name: "fields", value: fields)
            ]
            guard let url = components.url else {
                throw OpenFoodFactsError.invalidURL
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

            let networkStart = clock.now
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw CancellationError()
            } catch {
                logger.error("network error barcode=\(normalizedBarcode, privacy: .public) err=\(String(describing: error), privacy: .public)")
                throw OpenFoodFactsError.networkFailure
            }
            let networkMs = durationMs(networkStart.duration(to: clock.now))
            logger.debug("network ok barcode=\(normalizedBarcode, privacy: .public) elapsed_ms=\(networkMs, privacy: .public) bytes=\(data.count, privacy: .public)")

            guard let httpResponse = response as? HTTPURLResponse else {
                throw OpenFoodFactsError.invalidPayload
            }
            guard (200...299).contains(httpResponse.statusCode) else {
                throw OpenFoodFactsError.fetchFailed(statusCode: httpResponse.statusCode)
            }

            let decodeStart = clock.now
            let decoded: ProductResponse
            do {
                decoded = try JSONDecoder().decode(ProductResponse.self, from: data)
            } catch {
                logger.error("decode error barcode=\(normalizedBarcode, privacy: .public) err=\(String(describing: error), privacy: .public)")
                throw OpenFoodFactsError.invalidPayload
            }
            let decodeMs = durationMs(decodeStart.duration(to: clock.now))
            logger.debug("decode ok barcode=\(normalizedBarcode, privacy: .public) elapsed_ms=\(decodeMs, privacy: .public)")

            guard decoded.status == 1, let product = decoded.product else {
                throw OpenFoodFactsError.productNotFound
            }

            guard let mapped = Self.mapProduct(product, fallbackBarcode: decoded.code ?? normalizedBarcode) else {
                throw OpenFoodFactsError.productMissingNutrition
            }
            return mapped
        }

        inFlightByBarcode[normalizedBarcode] = task
        defer { inFlightByBarcode[normalizedBarcode] = nil }

        let product = try await task.value
        cacheByBarcode[normalizedBarcode] = CacheEntry(product: product, cachedAt: now)
        return product

    }

    static func mapProduct(_ product: OFFProduct, fallbackBarcode: String?) -> OpenFoodFactsProduct? {
        let trimmedCode = product.code?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedBarcode = trimmedCode.isEmpty ? fallbackBarcode : trimmedCode
        let barcode = (resolvedBarcode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !barcode.isEmpty else {
            return nil
        }

        let name = [product.productName, product.genericName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "Food"

        let trimmedServingSize = product.servingSize?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let servingDescription = trimmedServingSize.isEmpty ? nil : trimmedServingSize
        let nutriments = product.nutriments?.values ?? [:]
        let serving = servingBasis(for: product, description: servingDescription, nutriments: nutriments)
        let mappedNutrients = mapNutrients(from: nutriments, serving: serving)
            .withFiberOutsideCarbs(NetCarbs.leavesFiberOut(barcode: barcode))
        let calories = mappedNutrients["calories"] ?? 0
        guard calories > 0 || mappedNutrients.contains(where: { $0.key != "calories" && $0.value > 0 }) else {
            return nil
        }

        return OpenFoodFactsProduct(
            barcode: barcode,
            name: name,
            brand: {
                // Several are listed as "Ferrero, Nutella".
                let first = product.brands?.split(separator: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
                return first.isEmpty ? nil : first
            }(),
            calories: calories,
            nutrientValues: mappedNutrients.filter { $0.key != "calories" },
            servingAmount: serving.amount,
            servingUnit: serving.unit,
            servingDescription: serving.isListed ? servingDescription : nil,
            imageURL: URL(string: product.imageFrontSmallURL ?? product.imageFrontURL ?? "")
        )
    }

    /// The amount a product's numbers are given for.
    private struct ServingBasis {
        let amount: Double
        let unit: String
        /// Hundreds of grams or millilitres in the serving. Nil when the label doesn't say.
        let hundreds: Double?
        /// False when the product lists no usable serving, so 100 g stands in for one.
        let isListed: Bool
    }

    private static func servingBasis(
        for product: OFFProduct, description: String?, nutriments: [String: Double]
    ) -> ServingBasis {
        let quantity = product.servingQuantity.flatMap { $0 > 0 ? $0 : nil }
        let parsed = OpenFoodFactsServingParser.parsedServing(from: description, matchingAmount: quantity)
        if let amount = quantity ?? parsed?.amount {
            let unit = quantity == nil
                ? parsed?.unit ?? "serving"
                : OpenFoodFactsServingParser.normalizedServingUnit(
                    quantityUnit: product.servingQuantityUnit, servingSize: description, amount: amount
                )
            // Cups and spoons hold different weights of different foods, so only exact units convert.
            let isExact = ["g", "mg", "kg", "oz", "ml", "l", "fl oz"].contains(unit)
            let hundreds = isExact ? normalizedRecipeMeasurement(amount: amount, unit: unit).map { $0.value / 100 } : nil
            if hundreds != nil || nutriments.keys.contains(where: { $0.hasSuffix("_serving") }) {
                return ServingBasis(amount: amount, unit: unit, hundreds: hundreds, isListed: true)
            }
        } else if nutriments.keys.contains(where: { $0.hasSuffix("_serving") }) {
            return ServingBasis(amount: 1, unit: "serving", hundreds: nil, isListed: true)
        }
        guard nutriments.keys.contains(where: { $0.hasSuffix("_100g") }) else {
            return ServingBasis(amount: 1, unit: "serving", hundreds: nil, isListed: true)
        }
        let isLiquid = ["ml", "l"].contains(product.servingQuantityUnit?.lowercased() ?? "")
        return ServingBasis(amount: 100, unit: isLiquid ? "ml" : "g", hundreds: 1, isListed: false)
    }

    private static func mapNutrients(from nutriments: [String: Double], serving: ServingBasis) -> [String: Int] {
        var mapped: [String: Int] = [:]

        func set(_ key: String, _ name: String, multiplier: Double = 1) {
            func value(_ suffix: String) -> Double? { nutriments[name + suffix].flatMap { $0 >= 0 ? $0 : nil } }
            let perHundred = value("_100g")
            let amount: Double?
            if serving.isListed, let perServing = value("_serving") {
                amount = perServing
            } else if let perHundred {
                // Without a weight there is no way to turn this into one serving, so leave it out.
                amount = serving.hundreds.map { perHundred * $0 }
            } else {
                amount = value("")
            }
            guard let amount else { return }
            mapped[key] = Int((amount * multiplier).rounded())
        }

        // Weights are always listed in grams, whatever unit the label uses.
        let milligrams = 1_000.0, micrograms = 1_000_000.0
        set("calories", "energy-kcal")
        set("g_protein", "proteins")
        set("g_carbs", "carbohydrates")
        set("g_fat", "fat")
        set("g_saturated_fat", "saturated-fat")
        set("g_trans_fat", "trans-fat")
        set("g_fiber", "fiber")
        set("g_sugar", "sugars")
        set("g_added_sugar", "added-sugars")
        set("mg_sodium", "sodium", multiplier: milligrams)
        set("mg_cholesterol", "cholesterol", multiplier: milligrams)
        set("mg_potassium", "potassium", multiplier: milligrams)
        set("mg_calcium", "calcium", multiplier: milligrams)
        set("mg_iron", "iron", multiplier: milligrams)
        set("mg_vitamin_c", "vitamin-c", multiplier: milligrams)
        set("mcg_vitamin_a", "vitamin-a", multiplier: micrograms)
        set("mcg_vitamin_d", "vitamin-d", multiplier: micrograms)
        return mapped
    }

}
