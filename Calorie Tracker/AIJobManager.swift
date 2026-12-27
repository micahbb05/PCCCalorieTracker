import Combine
import FirebaseAppCheck
import Foundation
import UIKit
import UserNotifications

/// Uploads AI jobs, collects their results, and publishes them for the status card.
///
/// Results arrive two ways, whichever is first: as the response to the background upload, which iOS
/// delivers even when it has to launch the app, or by asking the server while the app is on screen.
@MainActor
final class AIJobManager: ObservableObject {
    static let shared = AIJobManager(store: AIJobStore.shared)

    @Published private(set) var jobs: [AIJob] = []
    /// True while something is stuck waiting for a connection.
    @Published private(set) var isOffline = false
    /// A finished job the user asked for by tapping its notification.
    @Published var requestedReviewID: String?
    /// The latest food this iPhone started to estimate because no Pro estimates are left.
    @Published private(set) var movedJobID: String?

    private let store: AIJobStore?
    private let baseURL: URL
    private let foregroundSession: URLSession
    private let makeUploadSession: (String, URLSessionDataDelegate) -> URLSession
    private let obtainPass: (() async throws -> AIJobPass)?
    /// Reads one picture without the server, or gives nil when the server should do it.
    private let readOnDevice: (Data, Bool) async -> Data?
    /// Whether food is estimated on this iPhone right now, given whether it already has a Pro estimate coming.
    private let runsHere: (Bool) async -> Bool
    /// Whether food may go to Google's AI, and the question when that isn't settled. Nil when it can't be asked now.
    private let isAllowed: () -> Bool
    private let askToUpload: () async -> Bool?
    /// Estimates food on this iPhone. Calls back once it knows the food isn't just numbers to copy.
    private let estimateHere: (AIJobRequest, @escaping @Sendable () -> Void) async throws -> Data

    private var uploadSessions: [String: URLSession] = [:]
    private var backgroundCompletionHandlers: [String: () -> Void] = [:]
    private lazy var uploadDelegate = AIJobUploadDelegate(manager: self)
    /// Server ids of uploads iOS is carrying for the app right now.
    private var uploads: Set<String> = []
    /// Server ids of pictures being read on this device, which the server knows nothing about yet.
    private var readings: Set<String> = []
    private var pollTask: Task<Void, Never>?
    private var pass: AIJobPass?
    private var registration: Task<AIJobPass, Error>?

    /// How long to leave a new share to the extension's own upload before sending it from here. Sending
    /// twice is safe: the server runs each id once.
    private let shareUploadGrace: TimeInterval = 20
    private let pollInterval: Duration = .seconds(3)
    private let passRenewalMargin: TimeInterval = 20 * 24 * 60 * 60

    init(
        store: AIJobStore?,
        baseURL: URL = AIJobAPI.baseURL,
        foregroundSession: URLSession = .shared,
        makeUploadSession: @escaping (String, URLSessionDataDelegate) -> URLSession = { identifier, delegate in
            URLSession(configuration: AIJobAPI.backgroundConfiguration(identifier: identifier), delegate: delegate, delegateQueue: nil)
        },
        obtainPass: (() async throws -> AIJobPass)? = nil,
        readOnDevice: @escaping (Data, Bool) async -> Data? = { image, prefersWeight in
            guard OnDeviceNutritionReader.isEnabled else { return nil }
            return await OnDeviceNutritionReader.read(image, prefersWeight: prefersWeight)
        },
        runsHere: @escaping (Bool) async -> Bool = { await CanopyAIAccess.shared.runsHere(hasPro: $0) },
        estimateHere: @escaping (AIJobRequest, @escaping @Sendable () -> Void) async throws -> Data = {
            try await OnDeviceFoodEstimator.estimate($0, onEstimate: $1)
        },
        isAllowed: @escaping () -> Bool = { AIConsent.food.isAllowed },
        askToUpload: @escaping () async -> Bool? = { await AIConsentQuestion.allowsUpload() }
    ) {
        self.store = store
        self.baseURL = baseURL
        self.foregroundSession = foregroundSession
        self.makeUploadSession = makeUploadSession
        self.obtainPass = obtainPass
        self.readOnDevice = readOnDevice
        self.runsHere = runsHere
        self.estimateHere = estimateHere
        self.isAllowed = isAllowed
        self.askToUpload = askToUpload
        jobs = store?.load() ?? []
    }

    // MARK: - Submitting

    /// Queues a request and returns its job id straight away; preparing and uploading happen behind it.
    @discardableResult
    func submit(
        _ kind: AIJob.Kind,
        fields: [String: Any],
        images: [AIJobImage] = [],
        needsPreparation: Bool = true,
        context: Data? = nil
    ) -> String {
        let job = AIJob(kind: kind, origin: .app, imageCount: images.count)
        jobs.append(job)
        requestNotificationPermissionIfNeeded()

        // Covers the moment before iOS takes over the upload, in case the user leaves immediately.
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AI upload")
        nonisolated(unsafe) let fields = fields
        let store = store
        // Details and several photos need judgment, so those always go to the server.
        let mayReadOnDevice = kind == .photo && images.count == 1 && fields["details"] == nil
        let prefersWeight = fields["portionMeasurementPreference"] as? String != AIPortionMeasurementPreference.preferHousehold.rawValue
        // Held back from polling until it is known where it goes.
        if job.isFood { readings.insert(job.serverID) }
        Task {
            defer { readings.remove(job.serverID) }
            do {
                guard let store else { throw AIJobError(message: "Couldn't save this on your phone.") }
                let prepared = try await Task.detached(priority: .userInitiated) {
                    let prepared = needsPreparation
                        ? images.map { AIJobImagePreparer.prepared($0.data) ?? $0 }
                        : images
                    try store.create(job, fields: fields, images: prepared, context: context)
                    return prepared
                }.value
                let staysHere = job.isFood ? await runsHere(false) : false
                if !staysHere, mayReadOnDevice, let image = prepared.first, let result = await readOnDevice(image.data, prefersWeight) {
                    finish(job.serverID, result: result)
                }
                readings.remove(job.serverID)
                if self.job(job.id) == nil {
                    store.remove(job.id) // Cancelled while it was being written.
                } else if self.job(job.id)?.serverID == job.serverID {
                    // Does nothing if it was read here. Details added meanwhile have already sent it.
                    await send(job.id, here: staysHere)
                    startPolling()
                }
            } catch {
                update(job.id) { $0.state = .failed; $0.errorMessage = error.localizedDescription }
            }
            UIApplication.shared.endBackgroundTask(backgroundTask)
        }
        return job.id
    }

    private func spendPro(on id: String) {
        guard let job = job(id), job.isFood, job.isInFlight, job.hasPro != true, (CanopyAIAccess.shared.freeLeft ?? 0) > 0 else { return }
        CanopyAIAccess.shared.countUse()
        update(id) { $0.hasPro = true }
    }

    func retry(_ id: String) {
        guard let job = job(id), job.state == .failed else { return }
        update(id) {
            $0.attempt += 1
            $0.state = .uploading
            $0.errorMessage = nil
            $0.problem = nil
        }
        Task {
            await send(id)
            startPolling()
        }
    }

    /// Asks the server about food this iPhone has estimated or is estimating. The free estimate stays until it answers.
    func redoOnline(_ ids: [String]) {
        for id in ids {
            guard let job = job(id), job.isFood, store?.hasRequest(id) == true else { continue }
            update(id) {
                $0.attempt += 1
                $0.state = .uploading
                $0.errorMessage = nil
                $0.problem = nil
            }
            Task {
                await upload(id)
                startPolling()
            }
        }
    }

    /// Photos and descriptions can be corrected until their foods are logged or discarded.
    func canAddDetails(to id: String) -> Bool {
        guard let job = job(id), job.kind == .photo || job.kind == .text else { return false }
        return job.isInFlight || store?.hasRequest(id) == true
    }

    /// Runs a job again with something the user added about the food. Works while the AI is still busy,
    /// and on a finished result, which stays available if the new run fails.
    func addDetails(_ text: String, to id: String, draft: AIJobDraft? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let store, canAddDetails(to: id) else { return }
        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AI details")
        Task {
            defer { UIApplication.shared.endBackgroundTask(backgroundTask) }
            // A photo that is still being prepared has no request to change yet.
            while let job = self.job(id), job.isInFlight, !store.exists(id) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let job = self.job(id), store.exists(id) else { return }
            let draft = draft ?? (job.state == .ready ? storedDraft(for: job) : nil)
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.addDetails(text, draft: draft, to: id)
                }.value
            } catch {
                update(id) { $0.errorMessage = "Couldn't send your details. Try again." }
                return
            }
            guard let previous = self.job(id) else { return }
            update(id) {
                $0.attempt += 1
                $0.state = .uploading
                $0.errorMessage = nil
                $0.hasAddedDetails = true
                // The server counts a correction to a finished answer as another estimate.
                if !previous.isInFlight { $0.hasPro = nil }
            }
            if previous.isInFlight {
                cancelUploads([previous.serverID])
                deleteFromServer([previous.serverID])
            }
            let staysHere = await runsHere(self.job(id)?.hasPro == true)
            await send(id, here: staysHere)
            startPolling()
        }
    }

    private func storedDraft(for job: AIJob) -> AIJobDraft? {
        switch job.kind {
        case .photo:
            return result(AIFoodPhotoAnalysisResult.self, for: job.id).map { AIJobDraft(items: $0.items.map(\.draftItem)) }
        case .text:
            return result(AITextMealAnalysisResult.self, for: job.id).map { AIJobDraft(items: $0.items.map(\.draftItem)) }
        case .chat, .plate, .recipe:
            return nil
        }
    }

    func firstPhoto(for id: String) async -> Data? {
        guard let store else { return nil }
        return await Task.detached(priority: .userInitiated) { store.firstPhoto(id) }.value
    }

    /// Forgets jobs whether they are finished, failed, or still running.
    func discard(_ ids: [String]) {
        let discarded = jobs.filter { ids.contains($0.id) }
        guard !discarded.isEmpty else { return }
        jobs.removeAll { ids.contains($0.id) }
        let serverIDs = discarded.map(\.serverID)
        for job in discarded {
            store?.remove(job.id)
        }
        cancelUploads(serverIDs)
        deleteFromServer(discarded.filter { $0.state != .ready }.map(\.serverID))
    }

    private func cancelUploads(_ serverIDs: [String]) {
        uploads.subtract(serverIDs)
        for session in uploadSessions.values {
            session.getAllTasks { tasks in
                tasks.filter { serverIDs.contains($0.taskDescription ?? "") }.forEach { $0.cancel() }
            }
        }
    }

    // MARK: - Refreshing

    /// Picks up shares and finished work, and restarts uploads that didn't survive the app being closed.
    func refresh() async {
        adoptStoredJobs()
        await migrateOldShareQueue()
        // Before looking for lost uploads, find the ones iOS is still carrying from an earlier launch.
        for task in await uploadSession(AIJobAPI.appSessionIdentifier).allTasks {
            if let serverID = task.taskDescription { uploads.insert(serverID) }
        }
        clearDeliveredNotifications()
        startPolling()
        // Keep the pass fresh even when idle: the share extension can't renew it.
        Task { _ = try? await validPass() }
    }

    /// Pauses polling; background uploads carry on without it.
    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Fingerprints of newly shared pictures, returned once.
    func takeSharedFingerprints() -> [SharedImageFingerprint] {
        let fingerprints = jobs.compactMap(\.sharedFingerprints).flatMap { $0 }
        for job in jobs where job.sharedFingerprints != nil {
            update(job.id) { $0.sharedFingerprints = nil }
        }
        return fingerprints
    }

    private func adoptStoredJobs() {
        let known = Set(jobs.map(\.id))
        let added = (store?.load() ?? []).filter { !known.contains($0.id) }
        guard !added.isEmpty else { return }
        jobs = (jobs + added).sorted { $0.createdAt < $1.createdAt }
    }

    /// The share extension may finish reading a screenshot after the app has already picked up its job.
    private func adoptSharesReadOnDevice() {
        let waiting = Set(jobs.filter { $0.origin == .share && $0.state == .uploading && $0.attempt == 0 }.map(\.id))
        guard !waiting.isEmpty else { return }
        for stored in store?.load() ?? [] where waiting.contains(stored.id) && stored.state == .ready {
            update(stored.id) {
                $0.state = .ready
                $0.foodNames = stored.foodNames
            }
        }
    }

    /// Versions before background uploads left shares in a separate queue for the app to scan.
    private func migrateOldShareQueue() async {
        guard let store else { return }
        for item in SmartLogImportInbox.pendingItems() {
            var job = AIJob(
                kind: item.images.isEmpty ? .text : .photo,
                origin: .share,
                imageCount: item.images.count,
                createdAt: item.createdAt
            )
            job.sharedFingerprints = item.images.compactMap(SharedImageFingerprint.init(imageData:))
            var fields: [String: Any] = [:]
            if item.images.isEmpty { fields["mealText"] = item.text ?? "" }
            let images = item.images.compactMap(AIJobImagePreparer.prepared)
            guard (try? store.create(job, fields: fields, images: images)) != nil else { continue }
            SmartLogImportInbox.remove(ids: [item.id])
        }
        adoptStoredJobs()
    }

    private func startPolling() {
        guard pollTask == nil, UIApplication.shared.applicationState != .background else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.jobs.contains(where: \.isInFlight) else { break }
                await self.pollOnce()
                try? await Task.sleep(for: self.pollInterval)
            }
            if !Task.isCancelled { self?.pollTask = nil }
        }
    }

    /// Publishing an equal value would still redraw the app, and polling sets this every few seconds.
    private func setOffline(_ value: Bool) {
        if isOffline != value { isOffline = value }
    }

    func pollOnce() async {
        adoptSharesReadOnDevice()
        // The app was closed, or the share sheet left it for the app.
        for job in jobs where job.state == .onDevice && !readings.contains(job.serverID) {
            Task { await estimate(job.id) }
        }
        let waiting = jobs.filter { $0.isInFlight && $0.state != .onDevice && !readings.contains($0.serverID) && store?.exists($0.id) == true }
        guard !waiting.isEmpty else { return }
        do {
            let pass = try await validPass()
            var request = AIJobAPI.request("aiJobResults", pass: pass, baseURL: baseURL)
            request.httpBody = try JSONEncoder().encode(["jobIds": waiting.map(\.serverID)])
            let (data, response) = try await foregroundSession.data(for: request)
            setOffline(false)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { invalidatePass() }
            guard status == 200 else { return }

            for outcome in try AIJobOutcome.list(from: data) {
                guard let job = waiting.first(where: { $0.serverID == outcome.serverID }) else { continue }
                if outcome.status == .unknown {
                    // The extension uploads nothing before that is allowed.
                    let mayBeUploadingElsewhere = isAllowed() && job.origin == .share && job.attempt == 0
                        && Date().timeIntervalSince(job.createdAt) < shareUploadGrace
                    if !uploads.contains(job.serverID), !mayBeUploadingElsewhere { await send(job.id) }
                } else {
                    apply(outcome)
                }
            }
        } catch {
            setOffline(Self.isConnectionProblem(error))
            let stuck = waiting.filter { $0.isFood && $0.state == .uploading }
            guard isOffline else { return }
            for job in stuck where await runsHere(job.hasPro == true) {
                // The connection went before it was sent, so it doesn't wait for one.
                guard self.job(job.id)?.serverID == job.serverID, self.job(job.id)?.state == .uploading else { continue }
                cancelUploads([job.serverID])
                await estimate(job.id)
            }
        }
    }

    // MARK: - Estimating on this iPhone

    /// Food goes to this iPhone or to the server; everything else always goes to the server.
    private func send(_ id: String, here: Bool? = nil) async {
        guard let job = job(id), job.isInFlight else { return }
        var staysHere = here ?? false
        if here == nil, job.isFood { staysHere = await runsHere(job.hasPro == true) }
        if staysHere { await estimate(id) } else { await upload(id) }
    }

    private func estimate(_ id: String) async {
        guard let store, let job = job(id), job.isInFlight, readings.insert(job.serverID).inserted else { return }
        defer { readings.remove(job.serverID) }
        update(id) { $0.state = .onDevice }
        do {
            let request = try await Task.detached(priority: .userInitiated) { try store.request(id) }.value
            let result = try await estimateHere(request) {
                Task { @MainActor in if CanopyAIAccess.shared.usesPhone { self.movedJobID = id } }
            }
            finish(job.serverID, result: result)
        } catch let error as OnDeviceEstimateError {
            fail(job.serverID, message: error.message, problem: error.problem)
        } catch {
            fail(job.serverID, message: OnDeviceEstimateError.failed.message)
        }
    }

    // MARK: - Uploading

    private func upload(_ id: String) async {
        guard let store, let job = job(id), job.isInFlight else { return }
        if !isAllowed() {
            // Stays queued when it can't be asked now; polling tries again.
            guard let isAllowed = await askToUpload() else { return }
            guard isAllowed else {
                return fail(job.serverID, message: "This needs Google's AI, which isn't allowed yet.")
            }
        }
        do {
            let pass = try await validPass()
            guard self.job(id)?.serverID == job.serverID else { return }
            uploads.insert(job.serverID)
            setOffline(false)
            AIJobAPI.startUpload(of: job, from: store, pass: pass, in: uploadSession(AIJobAPI.appSessionIdentifier), baseURL: baseURL)
        } catch where Self.isConnectionProblem(error) {
            setOffline(true) // Stays queued; polling tries again.
        } catch {
            // Only messages written for people; system errors can be a page of server text.
            fail(job.serverID, message: (error as? AIJobError)?.message ?? "AI couldn't be reached. Try again in a moment.")
        }
    }

    private func uploadSession(_ identifier: String) -> URLSession {
        if let session = uploadSessions[identifier] { return session }
        let session = makeUploadSession(identifier, uploadDelegate)
        uploadSessions[identifier] = session
        return session
    }

    /// iOS woke the app because uploads, its own or the share extension's, have finished.
    func handleBackgroundEvents(identifier: String, completion: @escaping () -> Void) {
        guard identifier == AIJobAPI.appSessionIdentifier || identifier.hasPrefix(AIJobAPI.shareSessionPrefix) else {
            completion()
            return
        }
        adoptStoredJobs()
        backgroundCompletionHandlers[identifier] = completion
        _ = uploadSession(identifier)
    }

    fileprivate func backgroundEventsFinished(identifier: String?) {
        guard let identifier else { return }
        backgroundCompletionHandlers.removeValue(forKey: identifier)?()
        if identifier.hasPrefix(AIJobAPI.shareSessionPrefix) {
            uploadSessions.removeValue(forKey: identifier)?.finishTasksAndInvalidate()
        }
    }

    fileprivate func uploadFinished(serverID: String, statusCode: Int?, data: Data, error: Error?) {
        uploads.remove(serverID)
        guard jobs.contains(where: { $0.serverID == serverID }) else { return }
        // An interrupted upload, such as one cut off by force-quitting, is sent again by polling.
        guard error == nil, let statusCode else { return }

        switch statusCode {
        case 200, 202:
            if let outcome = try? AIJobOutcome(from: data) {
                apply(outcome)
            } else {
                fail(serverID, message: "The server sent an unexpected reply. Try again.")
            }
        case 401:
            invalidatePass()
        default:
            let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            fail(serverID, message: body?["error"] as? String ?? "AI analysis isn't available right now (HTTP \(statusCode)).")
        }
    }

    // MARK: - Results

    private func apply(_ outcome: AIJobOutcome) {
        // The upload response and polling can both deliver the same result; only the first counts.
        guard let job = jobs.first(where: { $0.serverID == outcome.serverID }), job.isInFlight else { return }
        switch outcome.status {
        case .unknown:
            break
        case .pending, .processing:
            if job.state != .running { update(job.id) { $0.state = .running } }
        case .failed:
            fail(job.serverID, message: outcome.error ?? "AI analysis failed.")
            deleteFromServer([job.serverID])
        case .done:
            finish(job.serverID, result: outcome.result, cloud: true)
            deleteFromServer([job.serverID])
        }
    }

    private func finish(_ serverID: String, result: Data?, cloud: Bool = false) {
        guard let job = jobs.first(where: { $0.serverID == serverID }), job.isInFlight else { return }
        do {
            guard let store, let result else { throw AIJobError(message: "The result was empty. Try again.") }
            // Checked before saving, so a bad correction can't replace the result it was correcting.
            let (foodNames, isRecipe) = try Self.contents(of: result, kind: job.kind)
            try store.saveResult(result, for: job.id)
            // Count only after a usable cloud result has been decoded and saved.
            if cloud {
                spendPro(on: job.id)
                Task { await CanopyAIAccess.shared.refreshAccess() }
            }
            update(job.id) {
                $0.state = .ready
                $0.foodNames = foodNames
                $0.isRecipe = isRecipe ? true : nil
                $0.errorMessage = nil
            }
            // Photos and descriptions stay until logged or discarded, in case the user adds details.
            if job.kind != .photo && job.kind != .text { store.removeRequest(job.id) }
            announce(job, title: job.kind == .chat ? "Smart Log replied" : isRecipe ? "Your recipe is ready to review" : "Your food is ready to review", body: nil)
        } catch let error as AIJobError {
            fail(job.serverID, message: error.message)
        } catch {
            fail(job.serverID, message: "The result couldn't be read. Try again.")
        }
    }

    /// Reads the result, so one that can't be reviewed is reported now rather than on opening it.
    private static func contents(of result: Data, kind: AIJob.Kind) throws -> (foodNames: [String]?, isRecipe: Bool) {
        let decoder = JSONDecoder()
        switch kind {
        case .photo:
            let photo = try decoder.decode(AIFoodPhotoAnalysisResult.self, from: result)
            if let recipe = photo.recipe { return ([recipe.name], true) }
            let items = photo.items
            guard !items.isEmpty else { throw AIJobError(message: "AI did not find any foods.") }
            return (items.map(\.name), false)
        case .recipe:
            return ([try decoder.decode(ImportedRecipe.Response.self, from: result).recipe.name], true)
        case .text:
            let items = try decoder.decode(AITextMealAnalysisResult.self, from: result).items
            guard !items.isEmpty else { throw AIJobError(message: "AI could not find any foods from that text.") }
            return (items.map(\.name), false)
        case .chat:
            _ = try decoder.decode(SmartLogChatAnalysisResult.self, from: result)
            return (nil, false)
        case .plate:
            _ = try decoder.decode(PlateEstimateResponse.self, from: result)
            return (nil, false)
        }
    }

    private func fail(_ serverID: String, message: String, problem: AIJob.Problem? = nil) {
        guard let job = jobs.first(where: { $0.serverID == serverID }), job.isInFlight else { return }
        // A failed correction leaves the foods it was correcting ready to review.
        let hasEarlierResult = job.foodNames != nil
        update(job.id) {
            $0.state = hasEarlierResult ? .ready : .failed
            $0.errorMessage = message
            $0.problem = hasEarlierResult ? nil : problem
        }
        announce(job, title: hasEarlierResult ? "Couldn't update your food" : "AI analysis failed", body: message)
    }

    func result<T: Decodable>(_ type: T.Type, for id: String) -> T? {
        try? store?.result(type, for: id)
    }

    func context<T: Decodable>(_ type: T.Type, for id: String) -> T? {
        try? store?.context(type, for: id)
    }

    func job(_ id: String) -> AIJob? {
        jobs.first { $0.id == id }
    }

    private func update(_ id: String, _ change: (inout AIJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
        // A job still being written saves itself; don't let a bare record appear before its request.
        if store?.exists(id) == true { try? store?.save(jobs[index]) }
    }

    private func deleteFromServer(_ serverIDs: [String]) {
        // Best effort: the server drops anything left behind after three days.
        guard !serverIDs.isEmpty else { return }
        Task {
            guard let pass = try? await validPass() else { return }
            var request = AIJobAPI.request("aiJobDelete", pass: pass, baseURL: baseURL)
            request.httpBody = try? JSONEncoder().encode(["jobIds": serverIDs])
            _ = try? await foregroundSession.data(for: request)
        }
    }

    // MARK: - Upload pass

    private func currentPass() -> AIJobPass? {
        if pass == nil { pass = AIJobPass.load() }
        return pass
    }

    func refreshSubscriptionIdentity() async -> Bool {
        invalidatePass()
        return (try? await validPass()) != nil
    }

    private func invalidatePass() {
        guard var invalid = currentPass() else { return }
        invalid.validUntil = .distantPast
        pass = invalid
        invalid.save()
    }

    private func validPass() async throws -> AIJobPass {
        if let obtainPass { return try await obtainPass() }
        let existing = currentPass()
        if let existing, existing.validUntil.timeIntervalSinceNow > passRenewalMargin { return existing }
        do {
            // Shared, so two callers on a first launch don't register two different passes.
            let task = registration ?? Task { try await register(existing ?? .generate()) }
            registration = task
            defer { registration = nil }
            let renewed = try await task.value
            pass = renewed
            renewed.save()
            return renewed
        } catch {
            // Renewal is early, so a failed one doesn't matter while the current pass still works.
            if let existing, existing.isValid { return existing }
            throw error
        }
    }

    private func register(_ candidate: AIJobPass) async throws -> AIJobPass {
        var request = AIJobAPI.request("aiJobRegisterDevice", pass: candidate, baseURL: baseURL)
        try await BackendRequestAuth.applyHeaders(to: &request, includeAppleProof: true)
        request.httpBody = try JSONEncoder().encode(["deviceId": candidate.deviceID, "secret": candidate.secret])
        let (data, response) = try await foregroundSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw AIJobError(message: body?["error"] as? String ?? "AI analysis isn't available right now (HTTP \(status)).")
        }
        var registered = candidate
        // Matches the backend's 30 days, less a day for clock differences.
        registered.validUntil = Date().addingTimeInterval(29 * 24 * 60 * 60)
        return registered
    }

    static func isConnectionProblem(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let error = current {
            if error.domain == NSURLErrorDomain { return error.code != NSURLErrorCancelled }
            if error.domain == AppCheckErrorDomain, error.code == AppCheckErrorCode.serverUnreachable.rawValue { return true }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    // MARK: - Notifications

    private static let notificationPrefix = "ai-job."
    private static func notificationID(_ id: String) -> String { notificationPrefix + id }

    static func jobID(fromNotification identifier: String) -> String? {
        identifier.hasPrefix(notificationPrefix) ? String(identifier.dropFirst(notificationPrefix.count)) : nil
    }

    private func requestNotificationPermissionIfNeeded() {
        SmartMealReminderService.shared.requestAuthorizationIfNeeded { _ in }
    }

    /// Whatever they announced is on screen once the app is open.
    private func clearDeliveredNotifications() {
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let ids = notifications.map(\.request.identifier).filter { $0.hasPrefix("ai-job.") }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    private func announce(_ job: AIJob, title: String, body: String?) {
        if job.kind == .chat {
            if body == nil {
                SmartLogLiveActivityController.shared.markReady(detail: "Reply ready")
            } else {
                SmartLogLiveActivityController.shared.markFailed(detail: "Tap to retry")
            }
        }
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body ?? "Open Calorie Tracker to see it."
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: Self.notificationID(job.id), content: content, trigger: nil)
        )
    }
}

struct AIJobError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The server's view of one job.
struct AIJobOutcome {
    enum Status: String {
        case unknown, pending, processing, done, failed
    }

    let serverID: String
    let status: Status
    let result: Data?
    let error: String?

    init(from data: Data) throws {
        try self.init(json: JSONSerialization.jsonObject(with: data))
    }

    static func list(from data: Data) throws -> [AIJobOutcome] {
        let body = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try (body?["jobs"] as? [Any] ?? []).map { try AIJobOutcome(json: $0) }
    }

    private init(json: Any) throws {
        guard let object = json as? [String: Any],
              let serverID = object["jobId"] as? String,
              let status = (object["status"] as? String).flatMap(Status.init(rawValue:)) else {
            throw AIJobError(message: "The server sent an unexpected reply. Try again.")
        }
        self.serverID = serverID
        self.status = status
        result = try object["result"].map { try JSONSerialization.data(withJSONObject: $0) }
        error = object["error"] as? String
    }
}

/// Collects upload responses on the session's own queue and hands them to the manager.
private nonisolated final class AIJobUploadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private weak let manager: AIJobManager?
    private let lock = NSLock()
    private var received: [ObjectIdentifier: Data] = [:]

    init(manager: AIJobManager) {
        self.manager = manager
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { received[ObjectIdentifier(dataTask), default: Data()].append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let data = lock.withLock { received.removeValue(forKey: ObjectIdentifier(task)) } ?? Data()
        let statusCode = (task.response as? HTTPURLResponse)?.statusCode
        guard let serverID = task.taskDescription else { return }
        // The main queue keeps this ahead of `backgroundEventsFinished`.
        DispatchQueue.main.async { [manager] in
            MainActor.assumeIsolated {
                manager?.uploadFinished(serverID: serverID, statusCode: statusCode, data: data, error: error)
            }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let identifier = session.configuration.identifier
        DispatchQueue.main.async { [manager] in
            MainActor.assumeIsolated {
                manager?.backgroundEventsFinished(identifier: identifier)
            }
        }
    }
}
