import Foundation

/// A single snapshot for both the list and the keyboard Search action.
struct LocalFoodSearch {
    struct Section<Item> {
        var items: [Item] = []
        var limit = 0

        var disclosureCount = 0

        func forDisclosure(_ extra: Bool) -> Self {
            (disclosureCount > 0) == extra ? self : Self()
        }
    }

    var best: CanopyFood?
    var bestMenu: CanopyMenuItem?
    var saved = Section<CanopyFood>()
    var recent = Section<CanopyFood>()
    /// Recent foods logged only as a serving. They come after everything else.
    var unmeasured = Section<CanopyFood>()
    var served = Section<CanopyFood>()
    var plain = Section<CanopyFood>()
    var menu = Section<CanopyMenuItem>()
    var disclosureCount: Int {
        saved.disclosureCount + recent.disclosureCount + served.disclosureCount + plain.disclosureCount + menu.disclosureCount
    }

    let needsAI: Bool

    init(query: String, library: [CanopyFood], served dining: [CanopyFood], common: CanopyCommonSearch) {
        let words = CanopyTypedCalories.words(in: query)
        let typed = CanopyTypedAmount(words)
        let name = typed?.food ?? words
        let match = CanopyFoodQuery(name)
        let tokens = Set(CommonFoods.words(name))
        let mine = CanopyFoodLibrary.ownMatches(library, query: words, typed: typed)
        let recentFoods = mine.recent.filter { !$0.isUnmeasuredRecent }
        let unmeasuredFoods = mine.recent.filter(\.isUnmeasuredRecent)
        let pcc = CanopyFoodLibrary.matches(dining, query: words, typed: typed)
        let current = common.loadedScope == nil && common.loadedKey == CanopyCommonSearch.words(in: query).lowercased()
        let foods = current ? CanopyFoodLibrary.setting(typed, on: common.foods) : []
        let restaurants = current ? common.menu.map { $0.setting(typed) } : []
        let items = common.menuOf == nil ? restaurants : []
        var scores = current ? common.confidence : [:]
        for food in mine.saved + mine.recent + pcc {
            if match?.isWholeName(of: food) == true {
                scores[food.id] = 4
            } else if !tokens.isEmpty {
                // Logged names can include the restaurant even when the brand field is gone.
                // Strip only a recognized prefix, and never discard a requested brand.
                let dish = Set(CommonFoods.words(common.restaurant(for: food)?.dish ?? food.name))
                let parts = tokens.isSubset(of: dish) ? dish : Set(CommonFoods.words(food.name))
                if tokens == parts {
                    scores[food.id] = 4
                } else if CommonFoods.isVariation(parts, of: tokens) {
                    scores[food.id] = 2
                }
            }
        }

        func score(_ food: CanopyFood) -> Int {
            guard typed == nil || food.hasTypedAmount else { return 0 }
            return scores[food.id] ?? 0
        }
        let all = mine.saved + recentFoods + pcc + foods + items.map(\.usual)
        let direct = all.filter { score($0) > 0 }
        // Personal history breaks ties only after matching the dish and requested amount.
        let savedIDs = Set(mine.saved.map(\.id))
        func rank(_ food: CanopyFood) -> (Int, Int, Int, Int) {
            (score(food), savedIDs.contains(food.id) ? 1 : 0, food.logCount, food.wasEaten ? 1 : 0)
        }
        // A food with no real measurement is the best match only when nothing else is one.
        let winner = direct.max { rank($0) < rank($1) }
            ?? unmeasuredFoods.filter { score($0) > 0 }.max { rank($0) < rank($1) }
        let counted = CanopyTypedCalories(query) != nil
        needsAI = !counted && winner == nil && !(current && common.browsingRestaurant)
        var seen = Set<String>()
        func key(_ food: CanopyFood) -> String {
            if let restaurant = common.restaurant(for: food) {
                return CanopyFoodLibrary.normalized(restaurant.brand + " " + restaurant.dish)
            }
            let brand = CanopyFoodLibrary.normalized(food.source ?? "")
            let title = food.searchName
            return (brand.isEmpty || title.hasPrefix(brand + " ") ? "" : brand + " ") + title
        }
        let directKeys = Set(direct.map(key))
        if !counted, let winner {
            best = winner
            bestMenu = items.first { $0.usual.id == winner.id }
            seen.insert(key(winner))
        }
        // Retain weaker matches behind Show more, including sections with no direct results.
        // Your own foods are never held back for being weaker, only by their limit.
        func section<Item>(_ list: [Item], limit: Int, isMine: Bool = false, food: (Item) -> CanopyFood) -> Section<Item> {
            let strong = list.filter { score(food($0)) > 0 }
            let weak = list.filter { score(food($0)) == 0 }
            let shown = strong.filter { seen.insert(key(food($0))).inserted }
            let more = weak.filter {
                let identity = key(food($0))
                return !directKeys.contains(identity) && seen.insert(identity).inserted
            }
            if isMine { return Section(items: shown + more, limit: min(limit, shown.count + more.count)) }
            if !direct.isEmpty && shown.isEmpty {
                return Section(items: more, limit: common.revealedQuery == query ? more.count : 0,
                               disclosureCount: more.count)
            }
            return Section(items: shown + more, limit: min(limit, direct.isEmpty ? more.count : shown.count))
        }
        saved = section(mine.saved, limit: mine.savedLimit, isMine: true) { $0 }
        recent = section(recentFoods, limit: mine.recentLimit, isMine: true) { $0 }
        served = section(pcc, limit: 3) { $0 }
        plain = section(foods, limit: 3) { $0 }
        // Kept beside a common food of the same name, because its calories are your own.
        let ownKeys = Set((mine.saved + recentFoods).map(key))
        let others = unmeasuredFoods.filter { $0.id != best?.id && !ownKeys.contains(key($0)) }
        let ordered = others.filter { score($0) > 0 } + others.filter { score($0) == 0 }
        unmeasured = Section(items: ordered, limit: min(mine.recentLimit, ordered.count))
        menu = common.menuOf == nil ? section(items, limit: 3) { $0.usual } : Section(items: restaurants, limit: restaurants.count)
    }
}
