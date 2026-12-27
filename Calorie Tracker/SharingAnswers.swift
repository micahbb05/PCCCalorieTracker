import Foundation

struct SharingAnswer: Codable, Equatable, Sendable {
    var isOn: Bool
    /// When it was given. Zero for one from before this was kept.
    var givenAt: Double
}

/// Whether foods are shared and what may go to AI, kept with when each was decided so one answer covers every device.
/// What the app acts on stays where `FoodSharing` and `AIConsent` read it.
@MainActor
enum SharingAnswers {
    typealias Answers = [String: SharingAnswer]

    nonisolated static let key = "sharingAnswersData"

    static func saved(_ defaults: UserDefaults = .standard) -> Answers { decoded(defaults.string(forKey: key) ?? "") }

    nonisolated static func decoded(_ json: String) -> Answers {
        (try? JSONDecoder().decode(Answers.self, from: Data(json.utf8))) ?? [:]
    }

    /// The newest answer to each question. A no wins when neither is newer.
    nonisolated static func merged(_ answers: Answers, _ others: Answers) -> Answers {
        answers.merging(others) { one, other in
            if one.givenAt != other.givenAt { return one.givenAt > other.givenAt ? one : other }
            return one.isOn ? other : one
        }
    }

    /// Notes answers that are new or have changed. An unanswered question stays out, so it can't undo an answer elsewhere.
    /// - Parameter givenAt: For an answer that wasn't noted before.
    static func record(
        givenAt: Double = Date().timeIntervalSince1970,
        in defaults: UserDefaults = .standard, shared: UserDefaults? = AIJobAPI.sharedDefaults
    ) {
        let before = saved(defaults)
        var answers = before
        for (key, store) in questions(defaults, shared) {
            guard let isOn = store?.object(forKey: key) as? Bool, answers[key]?.isOn != isOn else { continue }
            answers[key] = SharingAnswer(isOn: isOn, givenAt: answers[key] == nil ? givenAt : Date().timeIntervalSince1970)
        }
        if answers != before { save(answers, defaults) }
    }

    /// Uses answers from another device.
    static func apply(_ answers: Answers, to defaults: UserDefaults = .standard, shared: UserDefaults? = AIJobAPI.sharedDefaults) {
        for (key, store) in questions(defaults, shared) {
            guard let answer = answers[key], store?.object(forKey: key) as? Bool != answer.isOn else { continue }
            store?.set(answer.isOn, forKey: key)
            if key == FoodSharing.enabledKey, !answer.isOn { FoodSharing.clear(defaults) }
        }
        if answers != saved(defaults) { save(answers, defaults) }
    }

    private static func questions(_ defaults: UserDefaults, _ shared: UserDefaults?) -> [(String, UserDefaults?)] {
        [(FoodSharing.enabledKey, defaults), (AIConsent.food.rawValue, shared), (AIConsent.week.rawValue, shared)]
    }

    private static func save(_ answers: Answers, _ defaults: UserDefaults) {
        defaults.set(StableJSON.string(answers) ?? "", forKey: key)
    }
}
