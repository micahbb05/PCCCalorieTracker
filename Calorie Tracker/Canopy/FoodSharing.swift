import SwiftUI

/// A food someone typed or scanned, as it is sent to be considered for the food list.
/// Only the food: not who ate it, when, how much of it, or with what.
nonisolated struct SharedFood: Codable, Equatable, Sendable {
    /// Where its numbers came from.
    enum Proof: String, Codable, Sendable { case typed, label, barcode }

    var name: String
    var brand: String?
    var amount: Double
    var unit: String
    var calories: Double
    var nutrients: [String: Double]
    var proof: Proof
    var barcode: String?

    /// Nil when it says too little to be a food others would look for.
    init?(name: String, brand: String? = nil, amount: Double, unit: String, calories: Double, nutrients: [String: Double], proof: Proof, barcode: String? = nil) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count(where: \.isLetter) >= 3, name.caseInsensitiveCompare("Manual Entry") != .orderedSame, amount > 0, calories > 0,
              ["g_protein", "g_carbs", "g_fat"].contains(where: { nutrients[$0, default: 0] > 0 }) else { return nil }
        self.name = name
        self.brand = brand
        self.amount = Self.rounded(amount)
        self.unit = unit
        self.calories = Self.rounded(calories)
        self.nutrients = nutrients.mapValues(Self.rounded)
        self.proof = proof
        self.barcode = proof == .barcode ? barcode : nil
    }

    private static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// The same for the same food, to send it only once.
    var key: String { "\(name.lowercased())|\((brand ?? "").lowercased())|\(amount)|\(unit)|\(calories)" }
}

extension SharedFood {
    @MainActor init?(_ food: CanopyFood, proof: Proof, brand: String? = nil, barcode: String? = nil) {
        // What AI filled in isn't from the food.
        let guessed = Set(food.estimatedNutrients ?? [])
        self.init(
            name: food.name, brand: brand, amount: food.servingAmount, unit: food.servingUnit, calories: food.calories,
            nutrients: food.nutrients.filter { !guessed.contains($0.key) }, proof: proof, barcode: barcode
        )
    }

    /// A scanned food after its review. Numbers changed by hand are no longer the package's.
    @MainActor init?(scanned: CanopyFood, reviewed: CanopyFood, proof: Proof, brand: String? = nil, barcode: String? = nil) {
        let keys = Set(scanned.nutrients.keys).union(reviewed.nutrients.keys)
        let isUnchanged = abs(scanned.calories - reviewed.calories) < 1
            && keys.allSatisfy { abs(scanned.nutrients[$0, default: 0] - reviewed.nutrients[$0, default: 0]) < 1 }
        var food = isUnchanged ? scanned : reviewed
        food.name = reviewed.name
        self.init(food, proof: isUnchanged ? proof : .typed, brand: brand, barcode: barcode)
    }
}

/// Sends typed and scanned foods to the server's queue. They are kept until there's a connection.
@MainActor
enum FoodSharing {
    static let enabledKey = "sharesFoods"
    private static let waitingKey = "foodsToShare"
    private static let sentKey = "foodsShared"
    private static let url = URL(string: "https://us-central1-calorie-tracker-364e3.cloudfunctions.net/submitFoods")!
    private static let mostAtOnce = 40
    private static var isSending = false

    /// Off until someone chooses to share.
    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: enabledKey) }

    /// Either way, in setup, when asked later or in Settings.
    static func hasAnswered(_ defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: enabledKey) != nil }

    static func answer(_ shares: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(shares, forKey: enabledKey)
        if !shares { clear(defaults) }
        SharingAnswers.record(in: defaults)
    }

    static func waiting(_ defaults: UserDefaults = .standard) -> [SharedFood] {
        defaults.data(forKey: waitingKey).flatMap { try? JSONDecoder().decode([SharedFood].self, from: $0) } ?? []
    }

    private static func keep(_ foods: [SharedFood], _ defaults: UserDefaults) {
        defaults.set(foods.isEmpty ? nil : try? JSONEncoder().encode(Array(foods.suffix(200))), forKey: waitingKey)
    }

    static func add(_ food: SharedFood?, to defaults: UserDefaults = .standard) {
        guard let food, isEnabled(defaults) else { return }
        let waiting = waiting(defaults)
        guard !waiting.contains(where: { $0.key == food.key }), !(defaults.stringArray(forKey: sentKey) ?? []).contains(food.key) else { return }
        keep(waiting + [food], defaults)
    }

    /// Turned off, nothing that was waiting is sent.
    static func clear(_ defaults: UserDefaults = .standard) { keep([], defaults) }

    /// Whenever the app opens or closes. Anything that fails waits for the next time.
    static func sendIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, !isSending, isEnabled(), !waiting().isEmpty else { return }
        isSending = true
        Task {
            defer { isSending = false }
            try? await send { request in
                var request = request
                try await BackendRequestAuth.applyHeaders(to: &request)
                return try await URLSession.shared.data(for: request).1
            }
        }
    }

    static func send(from defaults: UserDefaults = .standard, _ post: (URLRequest) async throws -> URLResponse) async throws {
        let foods = Array(waiting(defaults).prefix(mostAtOnce))
        guard isEnabled(defaults), !foods.isEmpty else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["foods": foods])
        let status = (try await post(request) as? HTTPURLResponse)?.statusCode ?? 0
        // A 400 would only fail again.
        guard status == 200 || status == 400 else { return }
        let sent = Set(foods.map(\.key))
        keep(waiting(defaults).filter { !sent.contains($0.key) }, defaults)
        defaults.set(((defaults.stringArray(forKey: sentKey) ?? []) + foods.map(\.key)).suffix(1000).map { $0 }, forKey: sentKey)
    }
}

/// Asks whether the foods someone types or scans may be shared. Nothing is shared before they say so.
struct CanopySharingQuestion: View {
    /// Nil when asked by itself.
    var progress: AlpineProgress?
    let onAnswer: (Bool) -> Void

    var body: some View {
        AlpinePage(
            progress: progress, title: "Share the foods you add?",
            detail: "Foods you type or scan can be added to the list everyone searches.", note: progress == nil ? "Optional" : nil
        ) {
            example
            VStack(alignment: .leading, spacing: 16) {
                part("What’s shared", "The food’s name, brand, serving, nutrition and barcode.")
                part("What stays private", "Who you are, when you ate it, how much you had, and the rest of your log.")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Foods are reviewed with AI, and added ones become public. Change this anytime in Settings.")
                    .foregroundStyle(Canopy.headSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link("Privacy policy", destination: URL(string: "https://calorie-tracker-364e3.web.app/privacy")!)
                    .foregroundStyle(Canopy.arc)
            }
            .font(.footnote)
        }
        .foregroundStyle(.white)
        .alpineBar {
            VStack(spacing: 0) {
                AlpineAction(title: "Share foods") { answer(true) }
                Button("Don’t share") { answer(false) }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .padding(.bottom, 10)
        }
    }

    private func answer(_ shares: Bool) {
        FoodSharing.answer(shares)
        onAnswer(shares)
    }

    /// What a shared food looks like.
    private var example: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Peanut crunch bar")
                Spacer(minLength: 0)
                Text("210 cal")
            }
            .font(.headline)
            Text("1 bar (50 g)").font(.subheadline).foregroundStyle(Canopy.headSecondary)
            CanopyStackingRow(spacing: 18, stackedSpacing: 4) {
                nutrient("10 g protein", Canopy.protein)
                nutrient("24 g carbs", Canopy.carbs)
                nutrient("8 g fat", Canopy.fat)
            }
            .font(.subheadline)
            .padding(.top, 11)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Example of a shared food: Peanut crunch bar, 1 bar, 210 calories, 10 grams protein, 24 grams carbs, 8 grams fat")
    }

    private func nutrient(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
        }
    }

    private func part(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(Canopy.headSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
