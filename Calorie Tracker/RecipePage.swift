import Foundation

// Compiled into both the app and the share extension.

/// The recipe on a web page, as text. Most recipe sites describe theirs to search engines, which is far shorter
/// and cleaner than the page; the page's own words are used when they don't.
nonisolated struct RecipePage: Sendable, Equatable {
    /// What the server accepts.
    static let maxLength = 20_000

    let text: String
    /// How to make it. Empty when the page doesn't say in a way that can be read.
    var steps: [String] = []
    var link: String?

    /// A page as it is in Safari, which includes what only appears after it loads or signs in.
    /// - Parameter structured: The page's JSON-LD blocks.
    init?(title: String, structured: [String], pageText: String) {
        if let recipe = structured.lazy.compactMap(Self.recipe(inJSON:)).first {
            (text, steps) = recipe
        } else {
            guard let words = Self.excerpt(pageText) else { return nil }
            text = "\(title)\n\(words)"
        }
    }

    init?(html: String) {
        self.init(
            title: Self.firstMatch("<title[^>]*>(.*?)</title>", in: html).map(Self.plain) ?? "",
            structured: Self.matches("<script[^>]*application/ld\\+json[^>]*>(.*?)</script>", in: html),
            pageText: Self.words(inHTML: html)
        )
    }

    /// Downloads a page. Nil when it can't be read, or needs a browser to show anything.
    static func load(_ url: URL, session: URLSession = .shared) async -> RecipePage? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        // iOS only allows secure connections, and nearly every site has one.
        if parts.scheme?.lowercased() == "http" { parts.scheme = "https" }
        guard parts.scheme?.lowercased() == "https", let secure = parts.url else { return nil }
        var request = URLRequest(url: secure, timeoutInterval: 15)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 8_000_000 else { return nil }
        var page = RecipePage(html: String(decoding: data, as: UTF8.self))
        page?.link = (http.url ?? secure).absoluteString
        return page
    }

    /// The link in shared text that is nothing but a link.
    static func link(in text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text) else { return nil }
        return isWebLink(url) ? url : nil
    }

    static func isWebLink(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host() != nil
    }

    // MARK: - What the site says about its recipe

    private static func recipe(inJSON json: String) -> (text: String, steps: [String])? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed),
              let recipe = recipe(in: object, depth: 0) else { return nil }
        let ingredients = strings(recipe["recipeIngredient"] ?? recipe["ingredients"])
        guard !ingredients.isEmpty else { return nil }
        // A yield is often given twice, as "4" and "4 servings".
        let yield = strings(recipe["recipeYield"]).max { $0.count < $1.count }
        let calories = (recipe["nutrition"] as? [String: Any]).flatMap { strings($0["calories"]).first }
        let lines = [
            strings(recipe["name"]).first ?? "",
            yield.map { "Makes: \($0)" } ?? "",
            calories.map { "Calories per serving: \($0)" } ?? "",
            "Ingredients:",
        ] + ingredients.map { "- \($0)" }
        let text = String(lines.filter { !$0.isEmpty }.joined(separator: "\n").prefix(maxLength))
        return (text, Array(steps(recipe["recipeInstructions"], depth: 0).prefix(60)))
    }

    /// Instructions come as one text, a list of texts, a list of steps, or sections that each hold steps.
    private static func steps(_ value: Any?, depth: Int) -> [String] {
        guard depth < 6 else { return [] }
        switch value {
        case let text as String:
            return text
                .replacingOccurrences(of: "(?i)<br\\s*/?>|</(p|li|div|h[1-6])>", with: "\n", options: .regularExpression)
                .split(whereSeparator: \.isNewline)
                // The steps are numbered when they are shown.
                .map { plain(String($0)).replacingOccurrences(of: "^(?i:step\\s+)?\\d{1,2}\\s*[.):]\\s+", with: "", options: .regularExpression) }
                .filter { !$0.isEmpty }
                .map { String($0.prefix(1_500)) }
        case let list as [Any]:
            return list.flatMap { steps($0, depth: depth + 1) }
        case let item as [String: Any]:
            if let inner = item["itemListElement"] {
                let inner = steps(inner, depth: depth + 1)
                if !inner.isEmpty { return inner }
            }
            // One step, so it stays whole even when it has more than one line.
            let whole = steps(item["text"] ?? item["name"], depth: depth + 1).joined(separator: " ")
            return whole.isEmpty ? [] : [whole]
        default:
            return []
        }
    }

    /// Recipes can be nested in lists and graphs with the rest of the page.
    private static func recipe(in object: Any, depth: Int) -> [String: Any]? {
        guard depth < 6 else { return nil }
        if let list = object as? [Any] {
            return list.lazy.compactMap { recipe(in: $0, depth: depth + 1) }.first
        }
        guard let object = object as? [String: Any] else { return nil }
        if strings(object["@type"]).contains(where: { $0.lowercased().hasSuffix("recipe") }) { return object }
        return ["@graph", "mainEntity", "mainEntityOfPage"].lazy
            .compactMap { object[$0].flatMap { recipe(in: $0, depth: depth + 1) } }.first
    }

    private static func strings(_ value: Any?) -> [String] {
        switch value {
        case let text as String: [plain(text)].filter { !$0.isEmpty }
        case let number as NSNumber: [number.stringValue]
        case let list as [Any]: list.flatMap { strings($0) }
        default: []
        }
    }

    // MARK: - The page's own words

    /// A long page is cut around its ingredients, which can come after pages of story and before pages of comments.
    private static func excerpt(_ text: String) -> String? {
        let text = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        guard text.count >= 80 else { return nil }
        // Room for the title.
        let limit = maxLength - 500
        guard text.count > limit else { return text }
        let heading = text.range(of: "\ningredients", options: [.caseInsensitive, .backwards])
            ?? text.range(of: "ingredients", options: .caseInsensitive)
        guard let heading else { return String(text.prefix(limit)) }
        let start = text.index(heading.lowerBound, offsetBy: -2_000, limitedBy: text.startIndex) ?? text.startIndex
        return String(text[start...].prefix(limit))
    }

    private static func words(inHTML html: String) -> String {
        var text = html
        for (pattern, replacement) in [
            ("<!--.*?-->", " "),
            ("<(script|style|noscript|svg|head|template)\\b.*?</\\1>", " "),
            ("</?(p|div|li|ul|ol|br|h[1-6]|tr|section|article|header|footer|dt|dd|table)\\b[^>]*>", "\n"),
            ("<[^>]+>", ""),
        ] {
            text = text.replacingOccurrences(of: "(?is)" + pattern, with: replacement, options: .regularExpression)
        }
        return decodingEntities(text)
    }

    private static func plain(_ text: String) -> String {
        decodingEntities(text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        // Numbered ones, such as &#189; and &#xBD;, both for ½.
        for match in matchRanges("&#(x?[0-9a-fA-F]+);", in: text).reversed() {
            let code = text[match.group]
            let value = code.hasPrefix("x") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
            guard let scalar = value.flatMap(Unicode.Scalar.init),
                  let whole = Range(NSRange(match.whole, in: text), in: result) else { continue }
            result.replaceSubrange(whole, with: String(Character(scalar)))
        }
        for (entity, character) in [
            "&nbsp;": " ", "&frac12;": "½", "&frac14;": "¼", "&frac34;": "¾", "&deg;": "°", "&quot;": "\"", "&apos;": "'",
            "&rsquo;": "’", "&lsquo;": "‘", "&ndash;": "–", "&mdash;": "—", "&eacute;": "é", "&ntilde;": "ñ", "&lt;": "<", "&gt;": ">",
        ] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        // Last, so "&amp;lt;" stays as written.
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func matchRanges(_ pattern: String, in text: String) -> [(whole: Range<String.Index>, group: Range<String.Index>)] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard let whole = Range($0.range, in: text), let group = Range($0.range(at: 1), in: text) else { return nil }
            return (whole, group)
        }
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        matchRanges(pattern, in: text).map { String(text[$0.group]) }
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? { matches(pattern, in: text).first }
}
