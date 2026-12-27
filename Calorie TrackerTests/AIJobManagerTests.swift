import XCTest
@testable import Calorie_Tracker

@MainActor
final class AIJobManagerTests: XCTestCase {
    private var directory: URL!
    private var store: AIJobStore!

    private let foods = #"{"mode":"food_photo","items":[{"name":"Bagel","servingAmount":1,"servingUnit":"bagel","estimatedServings":1,"calories":280,"protein":10,"sourceType":"estimated","nutrients":{}}]}"#

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = AIJobStore(directory: directory)
        JobServerStub.reset()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRequestFileIsValidJSONWithEveryImage() throws {
        let job = AIJob(kind: .photo, origin: .share, imageCount: 2)
        let images = [Data([1, 2, 3]), Data([4])].map { AIJobImage(data: $0, mimeType: "image/jpeg") }
        try store.create(job, fields: ["portionMeasurementPreference": "preferWeight"], images: images)

        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.requestURL(job.id))) as? [String: Any])
        XCTAssertEqual(body["kind"] as? String, "photo")
        XCTAssertEqual(body["portionMeasurementPreference"] as? String, "preferWeight")
        let sent = try XCTUnwrap(body["images"] as? [[String: String]])
        XCTAssertEqual(sent.map { Data(base64Encoded: $0["imageBase64"]!) }, images.map(\.data))
        XCTAssertEqual(store.load(), [job])
    }

    func testUploadResponseMakesTheJobReadyAndCleansUp() async throws {
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.foods)}"#) }
        let manager = makeManager()
        let id = manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)

        XCTAssertEqual(manager.job(id)?.isInFlight, true, "The card should appear before the upload finishes.")
        try await wait { manager.job(id)?.state == .ready }
        XCTAssertEqual(manager.job(id)?.foodNames, ["Bagel"])
        XCTAssertTrue(store.hasRequest(id), "The photo is kept so details can still be added.")
        try await wait { JobServerStub.deleted == ["\(id)-0"] }

        manager.discard([id])
        XCTAssertTrue(store.load().isEmpty)
    }

    func testPictureReadOnThisDeviceIsNeverUploaded() async throws {
        let manager = makeManager { _, _ in Data(self.foods.utf8) }
        let id = manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)
        try await wait { manager.job(id)?.state == .ready }
        XCTAssertEqual(manager.job(id)?.foodNames, ["Bagel"])
        XCTAssertEqual(JobServerStub.submitted, [])
        XCTAssertTrue(store.hasRequest(id), "Details can still be added, which sends it to the server.")
    }

    func testFoodEstimatedHereIsNeverUploaded() async throws {
        let manager = makeManager(runsHere: { _ in true }, estimateHere: { request, _ in
            XCTAssertTrue(request.text == "toast" || request.images == [Data([1])])
            return Data(self.foods.utf8)
        })
        let ids = [
            manager.submit(.text, fields: ["mealText": "toast"]),
            manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false),
        ]
        for id in ids { try await wait { manager.job(id)?.state == .ready } }
        await manager.pollOnce()
        XCTAssertEqual(JobServerStub.submitted, [])
    }

    func testLabelIsReadWithoutAConnectionWhenTheOfflineSettingIsOff() async throws {
        JobServerStub.isOffline = true
        let manager = makeManager { _, _ in Data(self.foods.utf8) }
        let id = manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)
        try await wait { manager.job(id)?.state == .ready }
    }

    func testFoodWaitsForAConnectionWhenTheOfflineSettingIsOff() async throws {
        JobServerStub.isOffline = true
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.foods)}"#) }
        let manager = makeManager()
        let id = manager.submit(.text, fields: ["mealText": "toast"])
        try await wait { self.store.exists(id) }
        await manager.pollOnce()
        XCTAssertEqual(manager.job(id)?.state, .uploading)
        JobServerStub.isOffline = false
        try await wait { JobServerStub.failed > 1 }
        await manager.pollOnce()
        try await wait { manager.job(id)?.state == .ready }
        XCTAssertEqual(Set(JobServerStub.submitted), ["\(id)-0"])
    }

    func testFoodStillWaitingWhenTheConnectionGoesIsEstimatedHere() async throws {
        JobServerStub.isOffline = true
        var isOn = false
        let manager = makeManager(runsHere: { _ in isOn }, estimateHere: { _, _ in Data(self.foods.utf8) })
        let id = manager.submit(.text, fields: ["mealText": "toast"])
        try await wait { JobServerStub.failed > 0 }
        XCTAssertEqual(manager.job(id)?.state, .uploading)
        isOn = true
        await manager.pollOnce()
        try await wait { manager.job(id)?.state == .ready }
        XCTAssertEqual(JobServerStub.submitted, [])
    }

    func testEstimateInterruptedByClosingTheAppStartsAgain() async throws {
        var job = AIJob(kind: .text, origin: .share, imageCount: 0)
        job.state = .onDevice
        try store.create(job, fields: ["mealText": "toast"], images: [])
        let relaunched = makeManager(runsHere: { _ in true }, estimateHere: { _, _ in Data(self.foods.utf8) })
        await relaunched.pollOnce()
        try await wait { relaunched.job(job.id)?.state == .ready }
        XCTAssertEqual(JobServerStub.submitted, [])
    }

    func testProEstimateReplacesTheFreeOneAndAFailureKeepsIt() async throws {
        let manager = makeManager(runsHere: { _ in true }, estimateHere: { _, _ in Data(self.foods.utf8) })
        let id = manager.submit(.text, fields: ["mealText": "toast"])
        try await wait { manager.job(id)?.state == .ready }

        JobServerStub.submitReply = { _ in (500, #"{"error":"Busy"}"#) }
        manager.redoOnline([id])
        try await wait { manager.job(id)?.state == .ready && manager.job(id)?.errorMessage == "Busy" }
        XCTAssertEqual(manager.job(id)?.foodNames, ["Bagel"])

        let better = foods.replacingOccurrences(of: "Bagel", with: "Toast")
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(better)}"#) }
        manager.redoOnline([id])
        try await wait { manager.job(id)?.foodNames == ["Toast"] }
        XCTAssertNil(manager.job(id)?.errorMessage)
    }

    func testFoodWithAProEstimateKeepsItWhenSentAgain() async throws {
        var job = AIJob(kind: .text, origin: .app, imageCount: 0)
        job.hasPro = true
        try store.create(job, fields: ["mealText": "toast"], images: [])
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.foods)}"#) }
        let relaunched = makeManager(runsHere: { hasPro in !hasPro }) { _, _ in nil }
        await relaunched.pollOnce()
        try await wait { relaunched.job(job.id)?.state == .ready }
        XCTAssertEqual(JobServerStub.submitted, [job.serverID])
    }

    func testUnreadableLabelSaysSo() async throws {
        let manager = makeManager(runsHere: { _ in true }, estimateHere: { _, _ in throw OnDeviceEstimateError.label })
        let id = manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)
        try await wait { manager.job(id)?.state == .failed }
        XCTAssertEqual(manager.job(id)?.problem, .label)
    }

    func testPictureThisDeviceCannotReadIsUploadedOnlyAfterItGivesUp() async throws {
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.foods)}"#) }
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let manager = makeManager { _, _ in
            for await _ in gate { break }
            return nil
        }
        let id = manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)
        try await wait { self.store.exists(id) }
        await manager.pollOnce()
        XCTAssertEqual(JobServerStub.submitted, [], "Polling must not send a picture that is still being read.")
        open.yield()
        try await wait { manager.job(id)?.state == .ready }
        XCTAssertEqual(JobServerStub.submitted, ["\(id)-0"])
    }

    func testDetailsAndSeveralPhotosSkipThisDevice() async throws {
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.foods)}"#) }
        let manager = makeManager { _, _ in
            XCTFail("These need judgment.")
            return nil
        }
        let image = AIJobImage(data: Data([1]), mimeType: "image/jpeg")
        for id in [
            manager.submit(.photo, fields: ["details": "I had half"], images: [image], needsPreparation: false),
            manager.submit(.photo, fields: [:], images: [image, image], needsPreparation: false),
        ] {
            try await wait { manager.job(id)?.state == .ready }
        }
    }

    func testShareReadByTheExtensionIsPickedUpFromDisk() async throws {
        var job = AIJob(kind: .photo, origin: .share, imageCount: 1)
        try store.create(job, fields: [:], images: [])
        let manager = makeManager()
        job.state = .ready
        job.foodNames = ["Bagel"]
        try store.saveResult(Data(foods.utf8), for: job.id)
        try store.save(job)
        await manager.pollOnce()
        XCTAssertEqual(manager.job(job.id)?.state, .ready)
        XCTAssertEqual(manager.job(job.id)?.foodNames, ["Bagel"])
        XCTAssertEqual(JobServerStub.submitted, [])
    }

    func testPictureOfARecipeIsReadyAsARecipe() async throws {
        let recipe = #"{"mode":"recipe","items":[],"recipe":{"name":"Chili","servings":6,"ingredients":[{"name":"Beef","amount":2,"unit":"lb","calories":1600,"nutrients":{}}]}}"#
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(recipe)}"#) }
        let manager = makeManager()
        let photo = manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)
        let page = manager.submit(.recipe, fields: ["recipeText": "Chili"])
        for id in [photo, page] {
            try await wait { manager.job(id)?.state == .ready }
            XCTAssertEqual(manager.job(id)?.foodNames, ["Chili"])
            XCTAssertEqual(manager.job(id)?.isRecipe, true)
        }
    }

    func testResultFinishedWhileTheAppWasClosedIsCollectedOnRelaunch() async throws {
        var job = AIJob(kind: .photo, origin: .app, imageCount: 1)
        job.state = .running
        try store.create(job, fields: [:], images: [])
        JobServerStub.results[job.serverID] = #""status":"done","result":\#(foods)"#

        let relaunched = makeManager()
        await relaunched.pollOnce()

        XCTAssertEqual(relaunched.job(job.id)?.state, .ready)
        XCTAssertEqual(relaunched.result(AIFoodPhotoAnalysisResult.self, for: job.id)?.items.map(\.name), ["Bagel"])
        XCTAssertEqual(JobServerStub.submitted, [])
    }

    func testUploadLostToAForceQuitIsSentAgain() async throws {
        let job = AIJob(kind: .text, origin: .app, imageCount: 0)
        try store.create(job, fields: ["mealText": "toast"], images: [])
        JobServerStub.submitReply = { id in (202, #"{"jobId":"\#(id)","status":"processing"}"#) }

        let relaunched = makeManager()
        await relaunched.pollOnce()

        try await wait { JobServerStub.submitted == [job.serverID] }
        try await wait { relaunched.job(job.id)?.state == .running }
    }

    func testFreshShareIsLeftToTheExtensionButAnOldOneIsSent() async throws {
        let fresh = AIJob(kind: .text, origin: .share, imageCount: 0)
        let stale = AIJob(kind: .text, origin: .share, imageCount: 0, createdAt: Date().addingTimeInterval(-60))
        for job in [fresh, stale] { try store.create(job, fields: ["mealText": "toast"], images: []) }

        await makeManagerAndPoll()

        try await wait { !JobServerStub.submitted.isEmpty }
        XCTAssertEqual(JobServerStub.submitted, [stale.serverID])
    }

    func testFailureKeepsTheRequestAndRetriesUnderANewID() async throws {
        JobServerStub.submitReply = { _ in (429, #"{"error":"Daily limit reached."}"#) }
        let manager = makeManager()
        let id = manager.submit(.text, fields: ["mealText": "toast"])
        try await wait { manager.job(id)?.state == .failed }
        XCTAssertEqual(manager.job(id)?.errorMessage, "Daily limit reached.")

        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":{"items":[]}}"#) }
        manager.retry(id)
        try await wait { manager.job(id)?.state == .failed }
        XCTAssertEqual(manager.job(id)?.errorMessage, "AI could not find any foods from that text.")
        XCTAssertEqual(JobServerStub.submitted, ["\(id)-0", "\(id)-1"])
    }

    func testDetailsRerunAFinishedJobAndAFailureKeepsTheFirstResult() async throws {
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.foods)}"#) }
        let manager = makeManager()
        let id = manager.submit(.photo, fields: [:], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)
        try await wait { manager.job(id)?.state == .ready }

        JobServerStub.submitReply = { _ in (429, #"{"error":"Daily limit reached."}"#) }
        manager.addDetails(" with butter ", to: id)
        try await wait { manager.job(id)?.errorMessage != nil }

        XCTAssertEqual(manager.job(id)?.state, .ready)
        XCTAssertEqual(manager.result(AIFoodPhotoAnalysisResult.self, for: id)?.items.map(\.name), ["Bagel"])
        XCTAssertEqual(JobServerStub.submitted, ["\(id)-0", "\(id)-1"])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.requestURL(id))) as? [String: Any])
        XCTAssertEqual(body["details"] as? String, "with butter")
        XCTAssertEqual((body["previousItems"] as? [[String: Any]])?.first?["name"] as? String, "Bagel")
        XCTAssertEqual((body["images"] as? [Any])?.count, 1)
    }

    func testDetailsAddedWhileRunningReplaceTheRun() async throws {
        let manager = makeManager()
        let id = manager.submit(.photo, fields: ["details": "turkey"], images: [AIJobImage(data: Data([1]), mimeType: "image/jpeg")], needsPreparation: false)
        manager.addDetails("half of it", to: id)

        try await wait { JobServerStub.submitted.contains("\(id)-1") }
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.requestURL(id))) as? [String: Any])
        XCTAssertEqual(body["details"] as? String, "turkey\nhalf of it")
        manager.discard([id])
    }

    func testChatReplyLandsInTheConversationAfterRelaunch() async throws {
        let chatFile = directory.appendingPathComponent("chat.json")
        JobServerStub.submitReply = { id in (202, #"{"jobId":"\#(id)","status":"processing"}"#) }
        let firstJobs = makeManager()
        let firstChat = SmartLogChatRequestStore(jobs: firstJobs, fileURL: chatFile)
        firstChat.beginRequest(text: "two eggs", attachments: [], portionMeasurementPreference: .preferWeight)
        let id = try XCTUnwrap(firstChat.pendingJobID)
        try await wait { firstJobs.job(id)?.state == .running }
        firstJobs.stopPolling()

        JobServerStub.results["\(id)-0"] = #""status":"done","result":{"responseText":"Here are your eggs.","items":[]}"#
        let jobs = makeManager()
        let chat = SmartLogChatRequestStore(jobs: jobs, fileURL: chatFile)
        XCTAssertTrue(chat.isSending)
        await jobs.pollOnce()

        XCTAssertEqual(chat.messages.suffix(2).map(\.text), ["two eggs", "Here are your eggs."])
        XCTAssertFalse(chat.isSending)
        XCTAssertTrue(chat.hasUnreadReply)
        try await wait { jobs.jobs.isEmpty }
    }

    func testFinishedFoodIsReviewedTogether() {
        var recipe = AIJob(kind: .photo, origin: .app, imageCount: 1)
        recipe.isRecipe = true
        let photo = AIJob(kind: .photo, origin: .app, imageCount: 1), share = AIJob(kind: .photo, origin: .share, imageCount: 1)
        let text = AIJob(kind: .text, origin: .app, imageCount: 0), plate = AIJob(kind: .plate, origin: .app, imageCount: 1)
        let ready = [photo, recipe, text, plate, share]
        func ids(_ isCanopy: Bool) -> [[String]] { AIJobReview.groups(ready, isCanopy: isCanopy).map { $0.map(\.id) } }
        XCTAssertEqual(ids(true), [[photo.id, text.id, share.id], [recipe.id], [plate.id]])
        XCTAssertEqual(ids(false), [[share.id], [photo.id], [recipe.id], [text.id], [plate.id]])
        XCTAssertEqual(AIJobReview.groups([], isCanopy: true).count, 0)
    }

    func testFoodsCheckedTogetherKeepTheirOwnMeals() {
        let lunch = CanopyReviewOrigin(meal: .lunch, sentAt: Date()), snack = CanopyReviewOrigin(meal: .snack, sentAt: Date())
        let late = CanopyReviewOrigin(meal: .lunch, sentAt: Date(), day: "yesterday")
        XCTAssertEqual(CanopyReviewOrigin.labels(["a": lunch, "b": snack], picked: nil), ["a": "Lunch", "b": "Snack"])
        XCTAssertNil(CanopyReviewOrigin.meal([lunch, snack], picked: nil))
        // Nothing to tell apart once they go to the same meal.
        XCTAssertEqual(CanopyReviewOrigin.labels(["a": lunch, "b": snack], picked: .dinner), [:])
        XCTAssertEqual(CanopyReviewOrigin.meal([lunch, snack], picked: .dinner), .dinner)
        XCTAssertEqual(CanopyReviewOrigin.meal([lunch, lunch], picked: nil), .lunch)
        XCTAssertEqual(CanopyReviewOrigin.labels(["a": lunch, "b": late], picked: .dinner), ["a": "Dinner", "b": "Dinner yesterday"])
    }

    func testUploadPassSurvivesInTheSharedKeychain() throws {
        let original = AIJobPass.load()
        defer { original?.save() }
        var pass = AIJobPass.generate()
        XCTAssertFalse(pass.isValid)
        pass.validUntil = Date(timeIntervalSinceNow: 60)
        XCTAssertTrue(pass.save())
        XCTAssertEqual(AIJobPass.load()?.secret, pass.secret)
    }

    // MARK: - Typed food looked up from the plus tab

    private let meal = #"{"items":[{"name":"Eggs","servingAmount":2,"servingUnit":"eggs","estimatedServings":1,"calories":140,"protein":12,"sourceType":"estimated","nutrients":{}}]}"#

    func testLookupWaitsUntilItsPageIsShownAgain() async throws {
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.meal)}"#) }
        let manager = makeManager()
        let id = manager.submit(.text, fields: ["mealText": "two eggs"])
        var isShown = false
        let lookup = Task {
            try await CanopyLookup.answer(to: id, from: manager, isWanted: { true }, isShown: { isShown }, checkEvery: .milliseconds(10))
        }
        try await wait { manager.job(id)?.state == .ready }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotNil(manager.job(id), "While the page is hidden, the answer stays on the status bar.")
        isShown = true
        let answer = try await lookup.value
        XCTAssertEqual(answer.items.map(\.name), ["Eggs"])
        XCTAssertNil(manager.job(id), "Once shown on the page, it leaves the status bar.")
    }

    func testLookupLeftForAnotherFoodKeepsItsAnswer() async throws {
        JobServerStub.submitReply = { id in (200, #"{"jobId":"\#(id)","status":"done","result":\#(self.meal)}"#) }
        let manager = makeManager()
        let id = manager.submit(.text, fields: ["mealText": "two eggs"])
        do {
            _ = try await CanopyLookup.answer(to: id, from: manager, isWanted: { false }, isShown: { true }, checkEvery: .milliseconds(10))
            XCTFail("Nobody is waiting on the page.")
        } catch is CanopyLookupMoved {}
        try await wait { manager.job(id)?.state == .ready }
    }

    func testFailedLookupSaysWhyAndLeavesNothingBehind() async throws {
        JobServerStub.submitReply = { _ in (429, #"{"error":"Too many requests."}"#) }
        let manager = makeManager()
        let id = manager.submit(.text, fields: ["mealText": "two eggs"])
        do {
            _ = try await CanopyLookup.answer(to: id, from: manager, isWanted: { true }, isShown: { true }, checkEvery: .milliseconds(10))
            XCTFail("The server refused.")
        } catch let error as AIJobError {
            XCTAssertEqual(error.message, "Too many requests.")
        }
        XCTAssertNil(manager.job(id))
    }

    // MARK: - Helpers

    private func makeManager(
        runsHere: @escaping (Bool) async -> Bool = { _ in false },
        estimateHere: @escaping (AIJobRequest, @escaping @Sendable () -> Void) async throws -> Data = { _, _ in throw OnDeviceEstimateError.failed },
        readOnDevice: @escaping (Data, Bool) async -> Data? = { _, _ in nil }
    ) -> AIJobManager {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [JobServerStub.self]
        return AIJobManager(
            store: store,
            baseURL: URL(string: "https://example.test")!,
            foregroundSession: URLSession(configuration: configuration),
            makeUploadSession: { _, delegate in URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil) },
            obtainPass: { AIJobPass(deviceID: "device", secret: "secret", validUntil: .distantFuture) },
            readOnDevice: readOnDevice,
            runsHere: runsHere,
            estimateHere: estimateHere,
            isAllowed: { true },
            askToUpload: { true }
        )
    }

    private var keptAlive: AIJobManager?
    private func makeManagerAndPoll() async {
        let manager = makeManager()
        keptAlive = manager
        await manager.pollOnce()
    }

    private func wait(for condition: @MainActor () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out")
    }
}

/// Answers the job endpoints from memory.
private final class JobServerStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var isOffline = false
    /// Requests that found no connection.
    nonisolated(unsafe) static var failed = 0
    nonisolated(unsafe) static var submitReply: (String) -> (Int, String) = { _ in (500, "{}") }
    nonisolated(unsafe) static var results: [String: String] = [:]
    nonisolated(unsafe) static var submitted: [String] = []
    nonisolated(unsafe) static var deleted: [String] = []

    static func reset() {
        isOffline = false
        failed = 0
        submitReply = { id in (202, #"{"jobId":"\#(id)","status":"processing"}"#) }
        results = [:]
        submitted = []
        deleted = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        if Self.isOffline {
            Self.failed += 1
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let reply: (Int, String)
        switch request.url!.lastPathComponent {
        case "aiJobSubmit":
            let id = request.value(forHTTPHeaderField: "X-AI-Job-Id")!
            Self.submitted.append(id)
            reply = Self.submitReply(id)
        case "aiJobResults":
            let jobs = requestedIDs().map { id in #"{"jobId":"\#(id)",\#(Self.results[id] ?? #""status":"unknown""#)}"# }
            reply = (200, #"{"jobs":[\#(jobs.joined(separator: ","))]}"#)
        default:
            Self.deleted += requestedIDs()
            reply = (200, #"{"ok":true}"#)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.0, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func requestedIDs() -> [String] {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[0..<count]) }
            stream.close()
        }
        return (try? JSONDecoder().decode([String: [String]].self, from: body))?["jobIds"] ?? []
    }
}
