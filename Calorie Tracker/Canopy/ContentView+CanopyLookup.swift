import SwiftUI

/// The answer to a lookup is on the status bar now, or already reviewed from there.
struct CanopyLookupMoved: Error {}

enum CanopyLookup {
    /// Food asked about longer ago than this may belong to an earlier meal, so it is reviewed with the time it was sent.
    static let freshness: TimeInterval = 10 * 60

    /// Waits for a job as long as it takes, and takes it off the status bar once its answer can be seen.
    /// - Throws: `CanopyLookupMoved` when the answer isn't for the page any more. The job then stays.
    static func answer(
        to id: String, from jobs: AIJobManager,
        isWanted: () -> Bool, isShown: () -> Bool,
        checkEvery pause: Duration = .milliseconds(200)
    ) async throws -> AITextMealAnalysisResult {
        while true {
            try await Task.sleep(for: pause)
            guard isWanted(), let job = jobs.job(id) else { throw CanopyLookupMoved() }
            guard !job.isInFlight, isShown() else { continue }
            guard isFresh(job) else { throw CanopyLookupMoved() }
            let answer = jobs.result(AITextMealAnalysisResult.self, for: id)
            jobs.discard([id])
            guard job.state == .ready, let answer else {
                throw AIJobError(message: job.errorMessage ?? "The result couldn't be read. Try again.")
            }
            return answer
        }
    }

    static func isFresh(_ job: AIJob, now: Date = Date()) -> Bool {
        now.timeIntervalSince(job.createdAt) < freshness
    }
}

/// Asking AI about typed food from the plus tab. It is sent the same way as a photo, so it carries on after
/// leaving the app and waits for a signal. The answer goes under the search bar while that is still on screen,
/// and to the status bar otherwise.
extension ContentView {
    /// - Throws: `CanopyLookupMoved` when the answer isn't for the page any more.
    func lookUpCanopyText(_ text: String) async throws -> [CanopyPortion] {
        leaveCanopyLookup(isStillWanted: true)
        let id = aiJobs.submit(.text, fields: [
            "mealText": text,
            "portionMeasurementPreference": aiPortionMeasurementPreference.rawValue,
        ])
        canopy.lookupID = id
        canopy.lookupText = text
        defer { if canopy.lookupID == id { canopy.lookupID = nil } }
        return canopyEstimates(try await CanopyLookup.answer(
            to: id, from: aiJobs,
            isWanted: { canopy.lookupID == id && !reviewingAIJobIDs.contains(id) },
            isShown: { selectedTab == .add && UIApplication.shared.applicationState == .active }
        ))
    }

    /// Leaves a lookup to the status bar, or forgets it when its words were changed.
    func leaveCanopyLookup(isStillWanted: Bool) {
        guard let id = canopy.lookupID else { return }
        canopy.lookupID = nil
        if !isStillWanted { aiJobs.discard([id]) }
    }

    /// Forgets a lookup when what was logged is the food it was asked about. "Fries" doesn't answer "burger and fries".
    func dropCanopyLookup(answeredBy foods: [CanopyFood]) {
        guard canopy.lookupID != nil else { return }
        let words = CanopyTypedCalories.words(in: canopy.lookupText)
        guard !CanopyFoodLibrary.matches(foods, query: words, typed: CanopyTypedAmount(words)).isEmpty else { return }
        leaveCanopyLookup(isStillWanted: false)
    }

    /// Such as "Sent at 12:40 PM". Nil for food sent just now.
    func canopySentText(_ sentAt: Date?, now: Date = Date()) -> String? {
        guard let sentAt else { return nil }
        let day = centralDayIdentifier(for: sentAt)
        guard day != centralDayIdentifier(for: now) || now.timeIntervalSince(sentAt) >= 30 * 60 else { return nil }
        let time = sentAt.formatted(date: .omitted, time: .shortened)
        return day == todayDayIdentifier ? "Sent at \(time)" : "Sent \(canopyDayPhrase(day)) at \(time)"
    }
}
