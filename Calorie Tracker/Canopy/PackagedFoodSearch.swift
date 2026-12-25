import Foundation

/// Text search over Open Food Facts, for foods that aren't already in the log.
actor PackagedFoodSearch {
    static let shared = PackagedFoodSearch()

    /// Open Food Facts asks clients to stay under ten searches a minute.
    private static let maxRequestsPerMinute = 9

    private var cache: [String: [ContentView.FoodSearchResult]] = [:]
    private var requestDates: [Date] = []

    private struct Response: Decodable {
        let hits: [Hit]
    }

    struct Hit: Decodable {
        let code: String?
        let name: String?
        let brands: [String]
        let servingSize: String?
        let servingQuantity: Double?
        let nutriments: [String: Double]

        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        /// The data is crowd-sourced, so a field of the wrong type is skipped instead of failing the search.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            func string(_ key: String) -> String? { try? values.decode(String.self, forKey: Key(stringValue: key)) }
            code = string("code")
            name = string("product_name")
            brands = (try? values.decode([String].self, forKey: Key(stringValue: "brands")))
                ?? string("brands").map { [$0] } ?? []
            servingSize = string("serving_size")
            servingQuantity = (try? values.decode(Double.self, forKey: Key(stringValue: "serving_quantity")))
                ?? string("serving_quantity").flatMap(Double.init)
            var nutriments: [String: Double] = [:]
            if let nested = try? values.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: "nutriments")) {
                for key in nested.allKeys {
                    if let number = try? nested.decode(Double.self, forKey: key) { nutriments[key.stringValue] = number }
                }
            }
            self.nutriments = nutriments
        }
    }

    func search(_ text: String) async throws -> [ContentView.FoodSearchResult] {
        let query = Self.query(for: text)
        guard !query.isEmpty else { return [] }
        if let cached = cache[query] { return cached }
        try await waitForTurn()

        var components = URLComponents(string: "https://search.openfoodfacts.org/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "langs", value: "en"),
            URLQueryItem(name: "page_size", value: "40"),
            URLQueryItem(name: "fields", value: "code,product_name,brands,nutriments,serving_size,serving_quantity"),
        ]
        var request = URLRequest(url: components.url!, timeoutInterval: 12)
        request.setValue("CalorieTracker/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        let results = Self.results(from: try JSONDecoder().decode(Response.self, from: data).hits)
        cache[query] = results
        return results
    }

    private func waitForTurn() async throws {
        while true {
            requestDates.removeAll { $0.timeIntervalSinceNow < -60 }
            guard requestDates.count >= Self.maxRequestsPerMinute, let oldest = requestDates.first else { break }
            try await Task.sleep(for: .seconds(max(0.1, 60 + oldest.timeIntervalSinceNow)))
        }
        try Task.checkCancellation()
        requestDates.append(Date())
    }

    /// Plain words only, since the server reads punctuation as query syntax. The last word may be unfinished.
    static func query(for text: String) -> String {
        let words = text.lowercased()
            .components(separatedBy: .alphanumerics.inverted)
            .filter { !$0.isEmpty && !["and", "or", "not"].contains($0) }
        guard let last = words.last else { return "" }
        return (words.dropLast() + [last.count >= 3 ? last + "*" : last]).joined(separator: " ")
    }

    static func results(from hits: [Hit]) -> [ContentView.FoodSearchResult] {
        var seen: Set<String> = []
        let mapped = hits.compactMap { hit -> (result: ContentView.FoodSearchResult, isNorthAmerican: Bool)? in
            guard let result = result(from: hit) else { return nil }
            guard seen.insert("\(result.name)|\(result.brand ?? "")|\(result.calories)".lowercased()).inserted else { return nil }
            let digits = hit.code ?? ""
            return (result, digits.count <= 12 || digits.hasPrefix("0"))
        }
        // UPC codes are North American; otherwise the server's order stands.
        return Array((mapped.filter(\.isNorthAmerican) + mapped.filter { !$0.isNorthAmerican }).map(\.result).prefix(20))
    }

    private static func result(from hit: Hit) -> ContentView.FoodSearchResult? {
        guard let code = hit.code, !code.isEmpty,
              let name = hit.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              let energy = hit.nutriments["energy-kcal_100g"], energy > 0, energy <= 950 else { return nil }

        // Values are per 100 g or ml. Scale them only when the serving is in the same terms.
        let parsed = OpenFoodFactsServingParser.parsedServing(from: hit.servingSize, matchingAmount: hit.servingQuantity)
        let metricUnit = ["g", "ml"].contains(parsed?.unit ?? "") ? parsed!.unit : "g"
        let serving = hit.servingQuantity.flatMap { $0 > 0 && $0 <= 1500 ? $0 : nil }
            ?? (["g", "ml"].contains(parsed?.unit ?? "") ? parsed?.amount : nil)
        let amount = serving ?? 100
        let scale = amount / 100

        func scaled(_ key: String, _ multiplier: Double = 1) -> Int? {
            hit.nutriments["\(key)_100g"].flatMap { $0 >= 0 ? Int(($0 * scale * multiplier).rounded()) : nil }
        }
        let nutrients: [String: Int] = [
            "g_protein": scaled("proteins"),
            "g_carbs": scaled("carbohydrates"),
            "g_fat": scaled("fat"),
            "g_saturated_fat": scaled("saturated-fat"),
            "g_trans_fat": scaled("trans-fat"),
            "g_fiber": scaled("fiber"),
            "g_sugar": scaled("sugars"),
            "g_added_sugar": scaled("added-sugars"),
            "mg_sodium": scaled("sodium", 1000),
        ].compactMapValues { $0 }.withFiberOutsideCarbs(NetCarbs.leavesFiberOut(barcode: code))

        let brand = hit.brands.first
            .map { $0.hasPrefix("xx:") ? String($0.dropFirst(3)) : $0 }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ContentView.FoodSearchResult(
            id: "off-\(code)",
            source: .openFoodFacts,
            name: name,
            brand: brand?.isEmpty == false ? brand : nil,
            calories: Int((energy * scale).rounded()),
            nutrientValues: nutrients,
            servingAmount: amount,
            servingUnit: metricUnit,
            servingDescription: hit.servingSize
        )
    }
}
