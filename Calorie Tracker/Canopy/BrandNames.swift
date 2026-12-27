import Foundation

/// Store and maker names at the start or end of a food's name, so "Great Value Cottage Cheese" can be shown as
/// "Cottage Cheese" with "Great Value" below it. Only for showing: never rewrite a saved name or a historical log.
///
/// Names that are the food itself (Oreo, Snickers, Gatorade) or an ordinary word (Giant, Simply, Kind) are left out.
nonisolated enum BrandNames {
    ///
    /// `loosely` also takes names that are shown whole, like "Quest Bar", to find everything from a brand.
    static func split(_ name: String, loosely: Bool = false) -> (dish: String, brand: String)? {
        fromStart(name, loosely) ?? fromEnd(name, loosely)
    }

    /// The brand typed first, once a space or Search ends its name, and the food after it.
    static func filter(in text: String, submitted: Bool, from owned: Set<String>) -> (brand: String, rest: String)? {
        guard !owned.isEmpty else { return nil }
        var prefix = ""
        var result: (String, String)?
        for word in text.split(whereSeparator: \.isWhitespace) {
            prefix += key(word)
            if prefix.count > longest { break }
            guard let brand = brands[prefix], owned.contains(brand), word.endIndex != text.endIndex || submitted else { continue }
            let rest = text[word.endIndex...].drop(while: \.isWhitespace)
            if words.contains(prefix), !(submitted && rest.isEmpty) { continue }
            result = (brand, String(rest))
        }
        return result
    }

    /// What is left after a word that completes a longer name: "signature" once "kirkland" is already the filter.
    static func rest(of text: String, completing typed: String, submitted: Bool) -> String? {
        guard let word = text.split(whereSeparator: \.isWhitespace).first, word.endIndex != text.endIndex || submitted,
              let brand = brands[key(typed)], brands[key(typed + word)] == brand else { return nil }
        return String(text[word.endIndex...].drop(while: \.isWhitespace))
    }

    private static func fromStart(_ name: String, _ loosely: Bool) -> (dish: String, brand: String)? {
        var prefix = ""
        var result: (String, String)?
        for word in name.split(whereSeparator: { $0.isWhitespace || ":–—|".contains($0) }) {
            prefix += key(word)
            if prefix.count > longest { break }
            guard let brand = brands[prefix], let dish = dish(name[word.endIndex...], of: prefix, loosely) else { continue }
            result = (dish, brand)
        }
        return result
    }

    /// "Cottage Cheese (Great Value)", "Cottage Cheese, Great Value" and "Cottage Cheese by Great Value".
    private static func fromEnd(_ name: String, _ loosely: Bool) -> (dish: String, brand: String)? {
        for separator in [" (", " - ", " – ", " — ", ", ", " by ", " from "] {
            guard let range = name.range(of: separator, options: [.backwards, .caseInsensitive]) else { continue }
            let tail = key(name[range.upperBound...])
            if let brand = brands[tail], let dish = dish(name[..<range.lowerBound], of: tail, loosely) { return (dish, brand) }
        }
        return nil
    }

    /// Nil when what is left doesn't say which food it is, or the brand's name is part of the food's.
    private static func dish(_ text: Substring, of brand: String, _ loosely: Bool) -> String? {
        let dish = text.trimmingCharacters(in: separators)
        let words = dish.split(whereSeparator: { $0.isWhitespace || $0 == "-" }).map(key).filter { !$0.isEmpty }
        guard dish.contains(where: \.isLetter), loosely || !words.allSatisfy(vague.contains) else { return nil }
        // A Kiss is shown by its whole name, but it is still Hershey's.
        if !(loosely && brand == "hersheys"), let foods = ordinary[brand], words.contains(where: foods.contains) { return nil }
        return dish.prefix(1).uppercased() + dish.dropFirst()
    }

    private static let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":–—-,|®™"))

    private static func key(_ text: some StringProtocol) -> String {
        String(text).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Foods named after a place or a person, not the brand.
    private static let ordinary: [String: Set<String>] = [
        "philadelphia": ["roll", "rolls", "cheesesteak", "cheesesteaks", "steak", "style", "sushi", "pretzel"],
        "mission": ["burrito", "burritos", "style", "fig", "figs"],
        "dole": ["whip"],
        "arnold": ["palmer"],
        "goya": ["champuru", "chanpuru"],
        "hersheys": ["kiss", "kisses"],
    ]

    /// Brands that start the name of a food, or are ordinary words. Only Search turns these into a filter.
    private static let words: Set<String> = [
        "target", "silk", "daisy", "mission", "arnold", "dole", "goya", "pace", "sprouts", "philadelphia", "hersheys", "quest", "banquet", "hostess",
        "legion", "planters", "alexia", "thomas", "martins", "justins", "capecod", "peterpan", "neareast", "naturesown", "favoriteday",
    ]

    /// On their own these don't name a food: "Quest Bar" stays whole.
    private static let vague: Set<String> = [
        "bar", "bars", "shake", "shakes", "drink", "drinks", "original", "classic", "classics", "regular", "plain", "light", "lite", "zero", "diet",
        "free", "fat", "nonfat", "lowfat", "low", "sugar", "whole", "reduced", "organic", "natural", "pro", "plus", "mini", "minis", "flip", "triple",
        "vanilla", "chocolate", "strawberry", "blueberry", "peach", "caramel", "mint", "salted", "unsalted", "creamy", "crunchy", "brand", "value",
        "small", "medium", "large", "serving", "pack", "food", "foods", "and", "the", "of", "with", "singles", "2", "0", "1", "4",
    ]

    /// By every way it is written, without spaces or punctuation.
    private static let brands: [String: String] = {
        var brands: [String: String] = [:]
        for name in names { brands[key(name)] = name }
        for (spelling, name) in spellings { brands[key(spelling)] = name }
        return brands
    }()

    private static let longest = brands.keys.map(\.count).max() ?? 0

    private static let spellings = [
        "Kirkland": "Kirkland Signature", "Costco Kirkland": "Kirkland Signature", "Costco Kirkland Signature": "Kirkland Signature",
        "Trader Joe": "Trader Joe's", "Walmart Great Value": "Great Value", "Great Value Walmart": "Great Value", "HEB": "H-E-B",
        "365 Whole Foods": "365 by Whole Foods Market", "365 Whole Foods Market": "365 by Whole Foods Market", "365 Everyday Value": "365 by Whole Foods Market",
        "Whole Foods 365": "365 by Whole Foods Market", "Whole Foods": "Whole Foods Market", "Sam's Club Member's Mark": "Member's Mark",
        "Good and Gather": "Good & Gather", "Target Good & Gather": "Good & Gather", "Target Good and Gather": "Good & Gather", "Stop and Shop": "Stop & Shop",
        "Ben and Jerry's": "Ben & Jerry's", "Bell and Evans": "Bell & Evans", "GreenWise": "Publix GreenWise", "Laughing Cow": "The Laughing Cow",
        "Uncle Ben's": "Ben's Original", "Hillshire": "Hillshire Farm", "Snyder's": "Snyder's of Hanover", "Land O Lakes": "Land O'Lakes",
        "Real Good Food": "Real Good Foods", "Bird's Eye": "Birds Eye", "Dave's Killer": "Dave's Killer Bread", "Thomas": "Thomas'",
    ]

    private static let names = [
        // Stores and their own brands
        "Publix", "Publix GreenWise", "Walmart", "Great Value", "Marketside", "Bettergoods", "Sam's Choice", "Sam's Club", "Member's Mark", "Costco",
        "Kirkland Signature", "Trader Joe's", "Aldi", "Specially Selected", "Simply Nature", "Millville", "Clancy's", "Friendly Farms", "Happy Farms",
        "Lidl", "Target", "Good & Gather", "Market Pantry", "Archer Farms", "Favorite Day", "Whole Foods Market", "365 by Whole Foods Market",
        "Kroger", "Simple Truth", "Private Selection", "Meijer", "Safeway", "Signature Select", "Signature Farms", "O Organics", "Albertsons",
        "H-E-B", "Wegmans", "Food Lion", "Harris Teeter", "Winn-Dixie", "Hannaford", "Stop & Shop", "ShopRite", "Sprouts", "Hy-Vee", "WinCo",
        "Piggly Wiggly", "Wawa", "Sheetz", "Buc-ee's", "7-Eleven", "Walgreens", "Nature's Promise", "Wholesome Pantry", "Fresh Thyme",
        // Dairy
        "Chobani", "Fage", "Oikos", "Siggi's", "Noosa", "Stonyfield", "Dannon", "Yoplait", "Activia", "Fairlife", "Horizon Organic", "Organic Valley",
        "Lactaid", "Oatly", "Califia Farms", "Silk", "Daisy", "Breakstone's", "Good Culture", "Cabot", "Tillamook", "Sargento", "Kraft", "Philadelphia",
        "Land O'Lakes", "Kerrygold", "Galbani", "BelGioioso", "Polly-O", "Frigo", "Crystal Farms", "Athenos", "Boursin", "The Laughing Cow",
        "Ben & Jerry's", "Häagen-Dazs", "Breyers", "Halo Top", "Talenti", "Blue Bell", "Turkey Hill", "Yasso", "Edy's", "Dreyer's",
        "Eggland's Best", "Vital Farms",
        // Meat, fish and meatless
        "Tyson", "Perdue", "Oscar Mayer", "Ball Park", "Boar's Head", "Hormel", "Jimmy Dean", "Smithfield", "Applegate", "Hillshire Farm", "Johnsonville",
        "Nathan's", "Hebrew National", "Butterball", "Jennie-O", "Foster Farms", "Just Bare", "Bell & Evans", "Real Good Foods", "Kevin's Natural Foods",
        "StarKist", "Bumble Bee", "Chicken of the Sea", "Wild Planet", "Gorton's", "SeaPak", "Beyond Meat", "Gardein", "MorningStar Farms", "Lightlife",
        // Bread and baking
        "Nature's Own", "Sara Lee", "Dave's Killer Bread", "Arnold", "Oroweat", "Pepperidge Farm", "Food for Life", "Thomas'", "Schar", "Udi's", "Mission",
        "Guerrero", "La Banderita", "Bob's Red Mill", "King Arthur", "Pillsbury", "Betty Crocker", "Duncan Hines", "Krusteaz", "Aunt Jemima", "Martin's",
        // Pantry and sauces
        "Quaker", "Kellogg's", "General Mills", "Kashi", "Campbell's", "Progresso", "Swanson", "Rao's", "Prego", "Ragú", "Barilla", "Banza", "Hunt's",
        "Del Monte", "Green Giant", "Birds Eye", "Cascadian Farm", "Bush's", "Goya", "Old El Paso", "Ortega", "Amy's", "Annie's", "Ben's Original", "Knorr",
        "Near East", "Zatarain's", "Heinz", "Hellmann's", "Best Foods", "Duke's", "Sir Kensington's", "Primal Kitchen", "French's", "Hidden Valley",
        "Kikkoman", "Lee Kum Kee", "Huy Fong", "Sweet Baby Ray's", "Newman's Own", "Kinder's", "Sabra", "Jif", "Skippy", "Smucker's", "Justin's", "Peter Pan",
        "Welch's", "McCormick", "Pace", "Bibigo",
        // Frozen
        "Ore-Ida", "McCain", "Alexia", "Stouffer's", "Marie Callender's", "Lean Cuisine", "Healthy Choice", "Banquet", "DiGiorno", "Red Baron", "Tombstone",
        "Totino's", "Eggo", "Kodiak Cakes", "Kodiak",
        // Produce and juice
        "Dole", "Chiquita", "Driscoll's", "Taylor Farms", "Fresh Express", "Ocean Spray", "Mott's", "Tropicana", "Minute Maid", "Florida's Natural",
        // Snacks and sweets
        "Lay's", "Siete", "Utz", "Cape Cod", "Kettle Brand", "Snyder's of Hanover", "Nabisco", "Keebler", "Blue Diamond", "Planters", "Nature Valley", "Quest",
        "Hershey's", "Lindt", "Ghirardelli", "Godiva", "Cadbury", "Russell Stover", "Nestlé", "Little Debbie", "Hostess", "Entenmann's", "Tastykake",
        // Protein
        "Optimum Nutrition", "Premier Protein", "Dymatize", "Orgain", "Myprotein", "Legion",
    ]
}
