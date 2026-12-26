import SwiftUI

/// One of the lines in a dining hall, with its foods ready to log.
struct CanopyMenuLine: Identifiable {
    /// Its place in the menu, since two lines can share a name.
    let id: Int
    let name: String
    /// "Line 2". Nil for things like fruit that aren't in a numbered line.
    let number: String?
    let foods: [CanopyFood]
    /// Foods the menu has no calories for.
    let unlisted: [String]

    init?(_ line: MenuLine, id: Int) {
        let numbered = line.name.wholeMatch(of: /(?i)(line\s+\d+)\s*[-–—:]?\s*(.*)/)
        let rest = numbered.map { String($0.2) } ?? line.name
        self.id = id
        name = rest.isEmpty ? line.name : rest
        number = rest.isEmpty ? nil : numbered.map { $0.1.capitalized }

        var foods: [CanopyFood] = [], unlisted: [String] = [], seen = Set<String>()
        for item in line.items {
            let name = item.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Missing calories arrive as zero, but only listed ones are among the nutrients.
            if item.nutrientValues["calories"] == nil {
                if !name.lowercased().hasPrefix("closed"), seen.insert(name).inserted { unlisted.append(name) }
            } else {
                let food = CanopyFood(item, named: name)
                if seen.insert(food.id).inserted { foods.append(food) }
            }
        }
        guard !foods.isEmpty || !unlisted.isEmpty else { return nil }
        self.foods = foods
        self.unlisted = unlisted
    }

    static func lines(in menu: NutrisliceMenu) -> [CanopyMenuLine] {
        menu.lines.enumerated().compactMap { CanopyMenuLine($1, id: $0) }
    }
}

extension CanopyFood {
    /// A dining hall's food, with its serving put the way it is eaten.
    init(_ item: MenuItem, named name: String) {
        var nutrients = NutrientCatalog.acceptedImportedNutrientValues(item.nutrientValues)
        nutrients["calories"] = nil
        let serving = CanopyMenuServing(amount: item.servingAmount, unit: item.servingUnit)
        self.init(
            // The same food can be served in different amounts.
            id: "pcc-\(item.id)-\(name)-\(item.servingAmount)-\(item.servingUnit)",
            name: name,
            calories: item.calories,
            nutrients: nutrients,
            servingAmount: serving.amount,
            servingUnit: serving.unit,
            usualAmount: serving.isBulk ? min(4, serving.amount) : nil,
            origin: .packaged
        )
        metricServing = serving.metric
        asksAmount = serving.isBulk
    }
}

/// The menu's servings, such as "4 oz patty", as an amount of something that can be changed.
struct CanopyMenuServing {
    var amount: Double
    var unit: String
    var metric: (amount: Double, unit: String)?
    /// The kitchen's package rather than anyone's serving.
    var isBulk = false

    init(amount: Double, unit: String) {
        self.amount = amount
        self.unit = unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if self.unit.wholeMatch(of: /lbs?( .+)?/) != nil {
            // "4 lb bag" of vegetables.
            self.amount = amount * 16
            self.unit = "oz"
            isBulk = true
        } else if let thing = self.unit.wholeMatch(of: /oz (.+)/) {
            // One patty that weighs 4 oz, not four of them.
            metric = (amount, thing.1 == "bottle" ? "fl oz" : "oz")
            self.amount = 1
            self.unit = Self.names[String(thing.1)] ?? String(thing.1)
        } else if let thing = self.unit.wholeMatch(of: /count (.+)/) {
            self.unit = "\(CanopyUnit.number(amount))-count \(thing.1)"
            self.amount = 1
        } else if self.unit == "sub", amount > 2 {
            // Inches.
            self.unit = "\(CanopyUnit.number(amount))-inch sub"
            self.amount = 1
        } else {
            self.unit = Self.names[self.unit] ?? self.unit
            // "0.01 piece" is a piece of a hundred, so it is one.
            if amount < 0.25, normalizedRecipeMeasurement(amount: 1, unit: self.unit) == nil { self.amount = 1 }
        }
    }

    private static let names = ["pk": "package", "pc": "piece", "each": "serving", "tomatoe": "tomato"]
}

/// Today's dining hall menus. Each is downloaded when it is first looked at and kept for the day.
@Observable
final class CanopyMenuStore {
    static let shared = CanopyMenuStore()
    nonisolated static let enabledKey = "showsPCCMenu"

    struct Key: Hashable {
        let venue: DiningVenue
        let meal: NutrisliceMenuService.MenuType

        var id: String { "\(venue.rawValue)-\(meal.rawValue)" }
        /// "Four Winds lunch"
        var title: String { "\(venue.title) \(meal.title.lowercased())" }
    }

    enum State {
        case loading
        case loaded([CanopyMenuLine])
        /// With the reason, when the menu gives one.
        case closed(String?)
        case failed(String)
    }

    private var states: [Key: State] = [:]
    @ObservationIgnored private var kept = Kept(day: "", menus: [:])
    @ObservationIgnored private let service = NutrisliceMenuService()
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let fetch: (Key) async throws -> NutrisliceMenu
    @ObservationIgnored private let today: () -> String

    init(
        file: URL = .cachesDirectory.appending(path: "pcc-menus.json"),
        today: (() -> String)? = nil,
        fetch: ((Key) async throws -> NutrisliceMenu)? = nil
    ) {
        let service = service
        self.file = file
        self.today = today ?? { service.currentCentralDayIdentifier() }
        self.fetch = fetch ?? { try await service.fetchTodayMenu(for: $0.venue, menuType: $0.meal) }
    }

    /// The menu for this time of day.
    var mealNow: NutrisliceMenuService.MenuType { service.currentMenuType() }

    func state(of key: Key) -> State { states[key] ?? .loading }

    /// Every food on a menu that has been loaded, each once.
    func foods(of key: Key) -> [CanopyFood] {
        guard case let .loaded(lines) = states[key] else { return [] }
        var seen = Set<String>()
        return lines.flatMap(\.foods).filter { seen.insert($0.id).inserted }
    }

    /// Does nothing for a menu that is already here, until the day changes.
    func load(_ key: Key, retries: Bool = true) async {
        let day = today()
        if kept.day != day {
            states = [:]
            kept = Kept(day: day, menus: [:])
            states[key] = .loading
            if let saved = await Self.read(file), saved.day == day, kept.day == day {
                kept.menus.merge(saved.menus) { new, _ in new }
            }
        } else {
            switch states[key] {
            case nil: break
            case .failed: guard retries else { return }
            case .loading, .loaded, .closed: return
            }
        }
        if let menu = kept.menus[key.id] {
            states[key] = .loaded(CanopyMenuLine.lines(in: menu))
            return
        }
        states[key] = .loading
        // Not stopped by leaving the page, so coming back finds it done.
        await Task { await download(key, on: day) }.value
    }

    private func download(_ key: Key, on day: String) async {
        do {
            let menu = try await fetch(key)
            guard kept.day == day else { return }
            let lines = CanopyMenuLine.lines(in: menu)
            states[key] = lines.isEmpty ? .closed(nil) : .loaded(lines)
            guard !lines.isEmpty else { return }
            kept.menus[key.id] = menu
            await Self.write(kept, to: file)
        } catch {
            guard kept.day == day else { return }
            if case let NutrisliceMenuError.noMenuAvailable(reason) = error {
                states[key] = .closed(reason)
            } else {
                states[key] = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated struct Kept: Codable, Sendable {
        var day: String
        var menus: [String: NutrisliceMenu]
    }

    @concurrent private nonisolated static func read(_ file: URL) async -> Kept? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }
    }

    @concurrent private nonisolated static func write(_ kept: Kept, to file: URL) async {
        try? JSONEncoder().encode(kept).write(to: file, options: .atomic)
    }
}

/// The Menu tab on the Add page: a dining hall's lines, each opening to its foods.
struct CanopyMenuShelf<RowMenu: View>: View {
    let store: CanopyMenuStore
    @Binding var venue: DiningVenue
    @Binding var meal: NutrisliceMenuService.MenuType
    @Binding var picked: [CanopyPortion]
    /// Searches for a food the menu has no calories for.
    let onLookUp: (String) -> Void
    @ViewBuilder let rowMenu: (CanopyFood) -> RowMenu

    @State private var open: Set<String> = []

    private var key: CanopyMenuStore.Key { .init(venue: venue, meal: meal) }

    var body: some View {
        CanopyStackingRow(stackedSpacing: 0) {
            menu("Dining hall", $venue, DiningVenue.allCases, title: \.title)
            CanopyRowSpacer(minLength: 12)
            menu("Menu for", $meal, NutrisliceMenuService.MenuType.allCases, title: \.title)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        .listRowSeparator(.hidden)

        switch store.state(of: key) {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Getting the menu…").foregroundStyle(Canopy.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .listRowSeparator(.hidden)
        case let .loaded(lines):
            ForEach(lines) { line in
                let id = "\(key.id)-\(line.id)"
                let isOpen = open.contains(id)
                CanopyMenuLineHeading(line: line, isOpen: isOpen) {
                    withAnimation(.snappy) { if isOpen { open.remove(id) } else { open.insert(id) } }
                }
                if isOpen { foods(of: line) }
            }
        case let .closed(reason):
            message("No \(meal.title.lowercased()) menu today", reason ?? "\(venue.title) hasn’t posted one.")
        case let .failed(problem):
            message("The menu didn’t load", problem)
            Button("Try again") { Task { await store.load(key) } }
                .canopyTap(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Canopy.accent)
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private func foods(of line: CanopyMenuLine) -> some View {
        ForEach(line.foods) { food in
            CanopyPickRow(
                food: food, picked: $picked,
                place: line.unlisted.isEmpty && food.id == line.foods.last?.id ? .last : .middle
            )
            .contextMenu { rowMenu(food) }
        }
        ForEach(line.unlisted, id: \.self) { name in
            Button {
                Haptics.impact(.light)
                onLookUp(name)
            } label: {
                CanopyStackingRow(spacing: 12) {
                    Text(name).foregroundStyle(Canopy.ink)
                    CanopyRowSpacer(minLength: 0)
                    Text("No calories listed").font(.subheadline).foregroundStyle(Canopy.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .canopyTap(.plain)
            .accessibilityHint("Searches for it")
            .canopyCardRow(name == line.unlisted.last ? .last : .middle, vertical: 3)
        }
    }

    private func menu<Value: Hashable>(_ label: String, _ value: Binding<Value>, _ all: [Value], title: KeyPath<Value, String>) -> some View {
        Menu {
            Picker(label, selection: value) {
                ForEach(all, id: \.self) { Text($0[keyPath: title]).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(value.wrappedValue[keyPath: title])
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(Canopy.accent)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: value.wrappedValue)
        .accessibilityLabel(label)
        .accessibilityValue(value.wrappedValue[keyPath: title])
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.headline).foregroundStyle(Canopy.ink)
            Text(detail).foregroundStyle(Canopy.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
        .padding(.bottom, 8)
        .listRowSeparator(.hidden)
    }
}

/// A line's name and number. Closed, it is a card by itself; open, the top of the card with its foods.
/// Both are the same height, because a list moves rows that change height in two steps.
private struct CanopyMenuLineHeading: View {
    let line: CanopyMenuLine
    let isOpen: Bool
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button {
            Haptics.selection()
            onTap()
        } label: {
            HStack(spacing: 10) {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        number
                    }
                    Spacer(minLength: 4)
                } else {
                    name
                    Spacer(minLength: 4)
                    number.layoutPriority(1)
                }
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Canopy.secondary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityValue(isOpen ? "Open" : "Closed")
        .listRowInsets(EdgeInsets(top: Self.gap + 9, leading: 26, bottom: 9 + Self.barGap, trailing: 26))
        .listRowSeparator(.hidden)
        .listRowBackground(
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous)
                    .fill(Canopy.mealCard)
                    // Reaches a little under the next row, so no line shows between them.
                    .padding(.bottom, -1)
                    .opacity(isOpen ? 1 : 0)
                UnevenRoundedRectangle(
                    topLeadingRadius: 22, bottomLeadingRadius: isOpen ? 0 : 22,
                    bottomTrailingRadius: isOpen ? 0 : 22, topTrailingRadius: 22, style: .continuous
                )
                .fill(Canopy.mealBar(nil))
                .padding(.bottom, Self.barGap)
            }
            .padding(.top, Self.gap)
            .padding(.horizontal, 10)
        )
    }

    private static let gap: CGFloat = 6
    /// Between the bar and the first food.
    private static let barGap: CGFloat = 4

    private var name: some View {
        Text(line.name)
            .font(.headline)
            .foregroundStyle(Canopy.foodHeading(nil))
            .multilineTextAlignment(.leading)
            .canopyLineLimit(2)
    }

    @ViewBuilder
    private var number: some View {
        if let number = line.number {
            Text(number)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Canopy.secondary)
        }
    }
}

/// The switch in Settings.
struct CanopyMenuSetting: View {
    @AppStorage(CanopyMenuStore.enabledKey) private var isEnabled = false

    var body: some View {
        CanopySettingToggle(title: "PCC menu", detail: "Dining hall food on the Add page", isOn: $isEnabled)
    }
}
