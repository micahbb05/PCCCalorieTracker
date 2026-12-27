import Foundation

/// A single snapshot for both the list and the keyboard Search action.
struct LocalFoodSearch {
    struct Section<Item> {
        var items: [Item] = []
        var limit = 0
    }

    var best: CanopyFood?
    var bestMenu: CanopyMenuItem?
    var saved = Section<CanopyFood>()
    var recent = Section<CanopyFood>()
    var served = Section<CanopyFood>()
    var plain = Section<CanopyFood>()
    var menu = Section<CanopyMenuItem>()
    let recentFirst: Bool
    let needsAI: Bool

    init(query: String, library: [CanopyFood], served dining: [CanopyFood], common: CanopyCommonSearch) {
        let words = CanopyTypedCalories.words(in: query)
        let typed = CanopyTypedAmount(words)
        let name = typed?.food ?? words
        let match = CanopyFoodQuery(name)
        let tokens = Set(CommonFoods.words(name))
        let mine = CanopyFoodLibrary.ownMatches(library, query: words, typed: typed)
        recentFirst = mine.recentComesFirst
        let pcc = CanopyFoodLibrary.matches(dining, query: words, typed: typed)
        let current = common.loadedKey == CanopyCommonSearch.words(in: query).lowercased()
        let foods = current ? CanopyFoodLibrary.setting(typed, on: common.foods) : []
        let restaurants = current ? common.menu.map { $0.setting(typed) } : []
        let items = common.menuOf == nil ? restaurants : []
        var scores = current ? common.confidence : [:]
        for food in mine.saved + mine.recent + pcc {
            if match?.isWholeName(of: food) == true {
                scores[food.id] = 4
            } else if !tokens.isEmpty {
                let parts = Set(CommonFoods.words(food.name))
                if tokens.isSubset(of: parts), parts.subtracting(tokens).isSubset(of: CommonFoods.variations) {
                    scores[food.id] = 2
                }
            }
        }

        func score(_ food: CanopyFood) -> Int {
            guard typed == nil || food.hasTypedAmount else { return 0 }
            return scores[food.id] ?? 0
        }
        let all = mine.saved + mine.recent + pcc + foods + items.map(\.usual)
        let direct = all.filter { score($0) > 0 }
        // Existing order breaks ties, keeping the catalog's curated defaults and personal history.
        let winner = direct.max { (score($0), $0.wasEaten ? 1 : 0) < (score($1), $1.wasEaten ? 1 : 0) }
        let counted = CanopyTypedCalories(query) != nil
        needsAI = !counted && winner == nil && !(current && common.browsingRestaurant)
        var seen = Set<String>()
        func key(_ food: CanopyFood) -> String {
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
        func section<Item>(_ list: [Item], limit: Int, food: (Item) -> CanopyFood) -> Section<Item> {
            let strong = list.filter { score(food($0)) > 0 }
            let weak = list.filter { score(food($0)) == 0 }
            let shown = strong.filter { seen.insert(key(food($0))).inserted }
            let more = weak.filter {
                let identity = key(food($0))
                return !directKeys.contains(identity) && seen.insert(identity).inserted
            }
            return Section(items: shown + more, limit: min(limit, direct.isEmpty ? more.count : shown.count))
        }
        saved = section(mine.saved, limit: mine.savedLimit) { $0 }
        recent = section(mine.recent, limit: mine.recentLimit) { $0 }
        served = section(pcc, limit: 3) { $0 }
        plain = section(foods, limit: 3) { $0 }
        menu = common.menuOf == nil ? section(items, limit: 3) { $0.usual } : Section(items: restaurants)
    }
}
