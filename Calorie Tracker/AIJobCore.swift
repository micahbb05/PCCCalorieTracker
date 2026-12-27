import Foundation
import ImageIO
import Network
import Security
import UniformTypeIdentifiers

// Compiled into both the app and the share extension, so a share can upload without opening the app.

/// One AI request. The upload, the wait, and the result all live on disk in the shared app group, and the
/// server works on its own once the upload arrives, so none of it depends on the app staying open.
nonisolated struct AIJob: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case photo, text, chat, plate, recipe
    }

    enum Origin: String, Codable, Sendable {
        case app, share
    }

    enum State: String, Codable, Sendable {
        /// Not yet confirmed by the server.
        case uploading
        /// The server has it and will finish it whether or not the app is running.
        case running
        /// Being estimated on this iPhone. The server knows nothing about it.
        case onDevice
        case ready
        case failed
    }

    /// What this iPhone couldn't make out, when a better photo is the way on.
    enum Problem: String, Codable, Sendable {
        case label, numbers, photo
    }

    let id: String
    let kind: Kind
    let origin: Origin
    let createdAt: Date
    let imageCount: Int
    var attempt = 0
    var state = State.uploading
    var errorMessage: String?
    var problem: Problem?
    /// One of the free Pro estimates went to this, so it still gets it after the last one is gone.
    var hasPro: Bool?
    /// What was found, for the status card.
    var foodNames: [String]?
    /// The result is a recipe to save, even if it came from a photo. `foodNames` has its name.
    var isRecipe: Bool?
    /// How to make the recipe and the page it came from. Kept here because the server only works out ingredients.
    var recipeSteps: [String]?
    var recipeLink: String?
    /// The user added details after sending this. The text itself is in the request.
    var hasAddedDetails: Bool?
    /// Set on shares until the app has noted them, so screenshot detection doesn't offer the same picture.
    var sharedFingerprints: [SharedImageFingerprint]?

    /// Each retry is a new job to the server, which never runs the same id twice.
    var serverID: String { "\(id)-\(attempt)" }

    var isInFlight: Bool { state == .uploading || state == .running || state == .onDevice }

    /// Only food can be estimated on this iPhone.
    var isFood: Bool { kind == .photo || kind == .text }

    init(kind: Kind, origin: Origin, imageCount: Int, createdAt: Date = Date()) {
        id = UUID().uuidString
        self.kind = kind
        self.origin = origin
        self.imageCount = imageCount
        self.createdAt = createdAt
    }
}

/// The foods a correction applies to, as the user last saw them.
nonisolated struct AIJobDraft: Sendable {
    struct Item: Sendable, Equatable {
        let name: String
        /// Everything eaten, not one serving. So are the calories and nutrients.
        let amount: Double
        let unit: String
        let calories: Int
        let nutrients: [String: Int]
    }

    let items: [Item]
    /// This job's place among several reviewed together, so only one of them adds a food no photo shows.
    var index = 0
    var count = 1
}

/// What is in a food request, for estimating it on this iPhone.
nonisolated struct AIJobRequest: Sendable {
    var images: [Data] = []
    var text = ""
    var details = ""
    /// The foods the details correct.
    var previous: [AIJobDraft.Item] = []
    var prefersWeight = true
}

nonisolated struct AIJobImage: Sendable {
    let data: Data
    let mimeType: String
}

/// On-disk jobs: `AIJobs/<id>/{job,request,result,context}.json` inside the app group container.
nonisolated struct AIJobStore: Sendable {
    static let appGroupIdentifier = "group.Micah.Calorie-Tracker"

    let directory: URL

    static let shared: AIJobStore? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        .map { AIJobStore(directory: $0.appendingPathComponent("AIJobs", isDirectory: true)) }

    func requestURL(_ id: String) -> URL { file("request.json", id) }

    private func file(_ name: String, _ id: String) -> URL {
        folder(id).appendingPathComponent(name)
    }

    private func folder(_ id: String) -> URL {
        directory.appendingPathComponent(id, isDirectory: true)
    }

    /// Writes everything needed to upload the job. `fields` must include whatever the backend expects
    /// besides the kind and the images.
    func create(_ job: AIJob, fields: [String: Any], images: [AIJobImage], context: Data? = nil) throws {
        do {
            try FileManager.default.createDirectory(at: folder(job.id), withIntermediateDirectories: true)
            try writeRequest(for: job, fields: fields, images: images)
            try context?.write(to: file("context.json", job.id), options: .atomic)
            // Last, because a folder without it is ignored: nobody ever sees a half-written job.
            try save(job)
        } catch {
            remove(job.id)
            throw error
        }
    }

    /// Streams the images into the file one at a time; twenty photos at once would not fit in the share
    /// extension's memory limit.
    private func writeRequest(for job: AIJob, fields: [String: Any], images: [AIJobImage]) throws {
        var fields = fields
        fields["kind"] = job.kind.rawValue
        var head = try JSONSerialization.data(withJSONObject: fields)
        head.removeLast() // Reopen the object to append the images.

        let url = requestURL(job.id)
        try head.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#","images":["#.utf8))
        for (index, image) in images.enumerated() {
            try autoreleasepool {
                let separator = index == 0 ? "" : ","
                try handle.write(contentsOf: Data("\(separator){\"mimeType\":\"\(image.mimeType)\",\"imageBase64\":\"".utf8))
                try handle.write(contentsOf: image.data.base64EncodedData())
                try handle.write(contentsOf: Data("\"}".utf8))
            }
        }
        try handle.write(contentsOf: Data("]}".utf8))
    }

    func hasRequest(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: requestURL(id).path)
    }

    private static let requestLock = NSLock()

    /// Adds to the details in the request, which may include some written when the photo was taken.
    /// Without a draft, one already in the request stays.
    func addDetails(_ text: String, draft: AIJobDraft?, to id: String) throws {
        Self.requestLock.lock()
        defer { Self.requestLock.unlock() }
        let url = requestURL(id)
        guard var body = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        body["details"] = [body["details"] as? String, text].compactMap(\.self).joined(separator: "\n")
        if let draft {
            body["previousItems"] = draft.items.map { item -> [String: Any] in
                [
                    "name": item.name,
                    "amount": item.amount,
                    "unit": item.unit,
                    "calories": item.calories,
                    "nutrients": item.nutrients,
                ]
            }
            body["detailsGroup"] = ["index": draft.index, "count": draft.count]
        }
        try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes).write(to: url, options: .atomic)
    }

    func request(_ id: String) throws -> AIJobRequest {
        guard let body = try JSONSerialization.jsonObject(with: Data(contentsOf: requestURL(id))) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return AIJobRequest(
            images: (body["images"] as? [[String: Any]] ?? []).compactMap { ($0["imageBase64"] as? String).flatMap { Data(base64Encoded: $0) } },
            text: body["mealText"] as? String ?? "",
            details: body["details"] as? String ?? "",
            previous: (body["previousItems"] as? [[String: Any]] ?? []).compactMap { item in
                guard let name = item["name"] as? String, let amount = item["amount"] as? Double, let unit = item["unit"] as? String,
                      let calories = item["calories"] as? Int else { return nil }
                return AIJobDraft.Item(name: name, amount: amount, unit: unit, calories: calories, nutrients: item["nutrients"] as? [String: Int] ?? [:])
            },
            prefersWeight: body["portionMeasurementPreference"] as? String != "preferHousehold"
        )
    }

    /// The first photo in the request, to show which one a job is about.
    func firstPhoto(_ id: String) -> Data? {
        guard let data = try? Data(contentsOf: requestURL(id)),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let images = body["images"] as? [[String: Any]],
              let base64 = images.first?["imageBase64"] as? String else { return nil }
        return Data(base64Encoded: base64)
    }

    func save(_ job: AIJob) throws {
        try JSONEncoder().encode(job).write(to: file("job.json", job.id), options: .atomic)
    }

    func exists(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: file("job.json", id).path)
    }

    /// Every stored job, oldest first.
    func load() -> [AIJob] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .compactMap { name in
                guard let data = try? Data(contentsOf: file("job.json", name)) else { return nil }
                return try? JSONDecoder().decode(AIJob.self, from: data)
            }
            .sorted { $0.createdAt < $1.createdAt }
    }

    func saveResult(_ data: Data, for id: String) throws {
        try data.write(to: file("result.json", id), options: .atomic)
    }

    func result<T: Decodable>(_ type: T.Type, for id: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: file("result.json", id)))
    }

    func context<T: Decodable>(_ type: T.Type, for id: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: file("context.json", id)))
    }

    /// Drops the photos once nothing can need them again.
    func removeRequest(_ id: String) {
        try? FileManager.default.removeItem(at: requestURL(id))
    }

    func remove(_ id: String) {
        try? FileManager.default.removeItem(at: folder(id))
    }
}

/// Lets this device use the job endpoints. The app earns it with App Check, which the share extension
/// can't use, and leaves it in the shared keychain.
nonisolated struct AIJobPass: Codable, Equatable, Sendable {
    let deviceID: String
    let secret: String
    var validUntil: Date

    var isValid: Bool { validUntil > Date() }

    static func generate() -> AIJobPass {
        func token() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "") }
        return AIJobPass(deviceID: token(), secret: token() + token(), validUntil: .distantPast)
    }

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ai-job-pass",
        kSecAttrAccount as String: "device",
        kSecAttrAccessGroup as String: AIJobStore.appGroupIdentifier,
    ]

    static func load() -> AIJobPass? {
        var query = query
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(AIJobPass.self, from: data)
    }

    @discardableResult
    func save() -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        // Readable while locked, because uploads can finish with the phone in a pocket.
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(Self.query as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(Self.query.merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}

/// What may be sent to Google's AI. Saved where the share extension can read it. `SharingAnswers` keeps every device's the same.
nonisolated enum AIConsent: String, Sendable {
    /// Photos, described meals and recipes.
    case food = "allowsFoodAI"
    /// The weekly write-up, which includes weight and other Health data.
    case week = "allowsWeekAI"

    var isAllowed: Bool { AIJobAPI.sharedDefaults?.bool(forKey: rawValue) == true }
    var isDeclined: Bool { AIJobAPI.sharedDefaults?.object(forKey: rawValue) != nil && !isAllowed }

    func answer(_ isAllowed: Bool) { AIJobAPI.sharedDefaults?.set(isAllowed, forKey: rawValue) }
}

nonisolated enum AIJobAPI {
    static let baseURL = URL(string: "https://us-central1-calorie-tracker-364e3.cloudfunctions.net")!

    static let appSessionIdentifier = "Micah.Calorie-Tracker.ai-jobs"
    /// Followed by the job id: several shares can be in progress at once, each in its own process.
    static let shareSessionPrefix = "Micah.Calorie-Tracker.share.ai-jobs."

    /// The share extension can't read the app's own defaults.
    static let portionPreferenceKey = "aiPortionMeasurementPreference"
    /// Set when using AI needs a subscription.
    static let isLockedKey = "aiNeedsSubscription"
    /// No Pro estimates are left, so food is estimated on this iPhone.
    static let usesPhoneKey = "aiEstimatesOnDevice"
    /// The setting for estimating here without a connection. When off, requests wait until there is one.
    static let offlineKey = "estimateOnDeviceWhenOffline"

    static func isOffline() async -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["AI_OFFLINE"] != nil { return true }
        #endif
        for await path in NWPathMonitor() { return path.status != .satisfied }
        return false
    }
    static var sharedDefaults: UserDefaults? { UserDefaults(suiteName: AIJobStore.appGroupIdentifier) }

    static func request(_ path: String, pass: AIJobPass, baseURL: URL = baseURL) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(pass.deviceID, forHTTPHeaderField: "X-AI-Job-Device")
        request.setValue(pass.secret, forHTTPHeaderField: "X-AI-Job-Secret")
        return request
    }

    /// iOS carries these transfers on its own, so they continue while the app or extension is suspended.
    static func backgroundConfiguration(identifier: String) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.sharedContainerIdentifier = AIJobStore.appGroupIdentifier
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        // The server answers only when the AI is done, so allow for a long quiet stretch.
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 24 * 60 * 60
        return configuration
    }

    static func startUpload(of job: AIJob, from store: AIJobStore, pass: AIJobPass, in session: URLSession, baseURL: URL = baseURL) {
        var request = request("aiJobSubmit", pass: pass, baseURL: baseURL)
        request.setValue(job.serverID, forHTTPHeaderField: "X-AI-Job-Id")
        let task = session.uploadTask(with: request, fromFile: store.requestURL(job.id))
        task.taskDescription = job.serverID
        task.resume()
    }
}

nonisolated enum AIJobImagePreparer {
    private static let maxDimension = 1800
    private static let maxBytes = 900_000

    /// Shrinks a photo for upload. Decodes through ImageIO so full-size photos never load in full.
    static func prepared(_ data: Data) -> AIJobImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: maxDimension,
                  ] as CFDictionary) else { return nil }
            let isScreenshot = ScreenshotMark.isScreenshot(source)
            var smallest: Data?
            for quality in [0.82, 0.7, 0.6, 0.5, 0.4] {
                guard let jpeg = jpegData(image, quality: quality, isScreenshot: isScreenshot) else { continue }
                smallest = jpeg
                if jpeg.count <= maxBytes { break }
            }
            return smallest.map { AIJobImage(data: $0, mimeType: "image/jpeg") }
        }
    }

    private static func jpegData(_ image: CGImage, quality: Double, isScreenshot: Bool) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if isScreenshot { properties.merge(ScreenshotMark.properties) { $1 } }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
