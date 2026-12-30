import SwiftUI
import StoreKit

/// What the better estimates are called, in one place so the name is easy to change.
enum CanopyPro {
    static let name = "Pro"
    static let estimates = name + " estimates"
}

/// AI access mirrors the server's authoritative free balance and subscription status.
/// The open rollout remains available until the backend enables subscriptions.
@Observable
final class CanopyAIAccess {
    enum Plan: Equatable {
        /// Subscriptions aren't turned on.
        case open
        case free(left: Int)
        case subscribed(CanopyAIPlan)
        /// On the list of people who don't pay.
        case included
    }

    static let shared = CanopyAIAccess()
    static let freeUses = 5

    private(set) var plan = Plan.open { didSet { tellShareSheet() } }
    /// The place on the plus tab that asked for a subscription.
    var asking: CanopyAILock?
    /// Shown over the whole app.
    var notice: CanopyAINotice?
    private static let toldKey = "canopy.toldAboutPhoneEstimates"
    /// The change to free estimates is explained once, ever.
    private var wasTold = UserDefaults.standard.bool(forKey: toldKey)

    /// Nil when uses aren't counted.
    var freeLeft: Int? {
        if case let .free(left) = plan { left } else { nil }
    }
    /// What this iPhone can do by itself.
    var phone: OnDeviceFoodEstimator.Support { OnDeviceFoodEstimator.support }
    /// No Pro estimates are left, and this iPhone makes them instead.
    var usesPhone: Bool { freeLeft == 0 && phone == .ready }
    /// No Pro estimates are left, and this iPhone can't make its own.
    var isLocked: Bool { freeLeft == 0 && phone != .ready }

    /// Whether to estimate on this iPhone right now, for want of Pro estimates or of a connection.
    /// - Parameter hasPro: A Pro estimate was already spent on this food.
    func runsHere(hasPro: Bool = false) async -> Bool {
        if usesPhone, !hasPro { return true }
        guard phone == .ready, AIJobAPI.sharedDefaults?.bool(forKey: AIJobAPI.offlineKey) == true else { return false }
        return await AIJobAPI.isOffline()
    }

    /// Such as "3 Pro left". Nil when uses aren't counted or are gone.
    var leftText: String? {
        guard let left = freeLeft, left > 0 else { return nil }
        // An iPhone without estimates of its own has nothing for Pro to be better than.
        return phone == .missing ? "\(left) free left" : "\(left) \(CanopyPro.name) left"
    }

    /// True the first time someone gets a free estimate instead of a Pro one, and never again.
    func tellsNow() -> Bool {
        guard usesPhone, !wasTold, notice == nil else { return false }
        markTold()
        return true
    }

    private func markTold() {
        wasTold = true
        UserDefaults.standard.set(true, forKey: Self.toldKey)
    }
    /// Things that run by themselves must not spend someone's free uses.
    var runsByItself: Bool { freeLeft == nil }

    private init() {
        #if DEBUG
        switch ProcessInfo.processInfo.environment["AI_PLAN"] {
        case "free": plan = .free(left: Self.freeUses)
        case "free3": plan = .free(left: 3)
        case "used": plan = .free(left: 0)
        case "subscribed": plan = .subscribed(.yearly)
        case "included": plan = .included
        case "ended":
            plan = .free(left: 0)
            notice = .ended
            markTold()
        default: break
        }
        #endif
        tellShareSheet()
    }

    /// Call when AI has answered, so one that failed costs nothing.
    func countUse() {
        if case let .free(left) = plan { plan = .free(left: max(left - 1, 0)) }
    }

    private var countedDescriptions: Set<String> = []
    private var syncing = false
    private let queueKey = "canopy.pendingDescribeLogs"

    /// Every item returned by one Describe request carries the same receipt.
    func loggedDescriptions(_ receipts: [String]) {
        guard freeLeft != nil, !receipts.isEmpty else { return }
        var pending = Set(UserDefaults.standard.stringArray(forKey: queueKey) ?? [])
        for id in receipts where countedDescriptions.insert(id).inserted {
            if !id.hasPrefix("local-") && !pending.insert(id).inserted { continue }
            countUse()
        }
        UserDefaults.standard.set(Array(pending), forKey: queueKey)
        Task { await syncDescriptions() }
    }

    @MainActor
    func syncDescriptions() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        let defaults = UserDefaults.standard
        while let id = defaults.stringArray(forKey: queueKey)?.first {
            do { try await AITextMealService().confirmDescription(id) }
            catch { return } // Keep the receipt for the next launch or log.
            defaults.set((defaults.stringArray(forKey: queueKey) ?? []).filter { $0 != id }, forKey: queueKey)
        }
        await refreshAccess()
    }

    private(set) var subscriptionExpiration: Date?
    private(set) var subscriptionRenews = false
    private(set) var supportID: String?
    private var transactionUpdates: Task<Void, Never>?

    func startStoreKit() async {
        guard !CanopyStoreKit.isPreview else { return }
        if transactionUpdates == nil {
            transactionUpdates = Task { [weak self] in
                for await result in StoreKit.Transaction.updates {
                    guard let self else { return }
                    if case .verified(let transaction) = result,
                       CanopyAIPlan.allCases.contains(where: { CanopyStoreKit.productID($0) == transaction.productID }) {
                        if await self.refreshAccess(force: true) { await transaction.finish() }
                    }
                }
            }
        }
        await refreshAccess(force: await CanopyStoreKit.hasEntitlement())
    }

    @discardableResult
    func refreshAccess(force: Bool = false) async -> Bool {
        guard !CanopyStoreKit.isPreview else { return true }
        do {
            let status = try await CanopyStoreKit.status(refresh: force)
            switch status.plan {
            case "open": plan = .open
            case "included": plan = .included
            case "free":
                guard let left = status.left else { return false }
                if case .subscribed = plan, status.ended == true { notice = .ended }
                plan = .free(left: max(0, min(Self.freeUses, left)))
            case "subscribed":
                guard let period = status.period, ["monthly", "yearly"].contains(period) else { return false }
                plan = .subscribed(period == "monthly" ? .monthly : .yearly)
            default: return false
            }
            subscriptionExpiration = status.expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) }
            subscriptionRenews = status.renews == true
            supportID = status.account
            if let account = status.account, UserDefaults.standard.string(forKey: "canopy.aiRegisteredAccount") != account {
                if await AIJobManager.shared.refreshSubscriptionIdentity() {
                    UserDefaults.standard.set(account, forKey: "canopy.aiRegisteredAccount")
                }
            }
            return true
        } catch { return false }
    }

    /// Only the explicitly configured debug previews use simulated purchases.
    func previewSubscribe(to plan: CanopyAIPlan) {
        if CanopyStoreKit.isPreview { self.plan = .subscribed(plan) }
    }

    func restorePurchases() async throws -> Bool {
        try await AppStore.sync()
        guard await refreshAccess(force: await CanopyStoreKit.hasEntitlement()) else { throw URLError(.badServerResponse) }
        if case .subscribed = plan { return true }
        return false
    }

    /// The share sheet is a separate program, so it reads this from the storage they share.
    func tellShareSheet() {
        let defaults = AIJobAPI.sharedDefaults
        defaults?.set(isLocked, forKey: AIJobAPI.isLockedKey)
        defaults?.set(usesPhone, forKey: AIJobAPI.usesPhoneKey)
        defaults?.set(plan != .open, forKey: OnDeviceNutritionReader.planReadsKey)
    }
}

/// The two ways to pay. The prices are only for looking at: the real ones come from the App Store.
enum CanopyAIPlan: String, CaseIterable, Identifiable {
    case yearly = "Yearly", monthly = "Monthly"

    var id: Self { self }
    var price: String { self == .yearly ? "$39.99" : "$4.99" }
    var detail: String { self == .yearly ? "$3.33 a month" : "Cancel anytime" }
    var renewal: String { self == .yearly ? "Renews every year" : "Renews every month" }
}

/// Where someone met the lock, so the page can speak about what they were doing.
enum CanopyAILock: String, Identifiable {
    case photo, typed, writeUp, nutrients, settings

    var id: Self { self }

    /// Pro is only an upgrade where the iPhone can estimate by itself.
    private var isUpgrade: Bool { CanopyAIAccess.shared.phone != .missing }

    var title: String {
        switch self {
        case .photo, .typed, .settings: isUpgrade ? "Get \(CanopyPro.estimates)" : "Log food with AI"
        case .writeUp: "Get your full write-up"
        case .nutrients: "Fill in missing nutrients"
        }
    }

    var detail: String {
        switch self {
        case .photo where isUpgrade, .typed where isUpgrade, .settings where isUpgrade: "More accurate calories from food photos and meals you describe."
        case .photo: "Take a photo of your meal, and check it before it’s logged."
        case .typed: "Type a whole meal, and check it before it’s logged."
        case .settings: "Take a photo or type a whole meal, and check it before it’s logged."
        case .writeUp: "Read what went well this week and what to try next."
        case .nutrients: "AI estimates what the label didn’t list."
        }
    }
}

// MARK: - Subscribe

/// A short page over whatever someone was doing, so they never lose their place.
struct CanopySubscribeSheet: View {
    let lock: CanopyAILock
    /// Runs once subscribed, to use it for what was being done.
    var onSubscribe: () -> Void = {}
    /// Shows on the sheet's glass, where the usual fill is as dark as what's behind it.
    private static let faint = Canopy.ink.opacity(0.08)
    @State private var plan = CanopyAIPlan.yearly
    @State private var storeProducts: [Product] = []
    @State private var isBusy = false
    @State private var message: String?
    @State private var trialEligible = false
    private var selectedProduct: Product? { storeProducts.first { $0.id == CanopyStoreKit.productID(plan) } }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(lock.title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Canopy.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(lock.detail).foregroundStyle(Canopy.secondary)
                    if CanopyAIAccess.shared.isLocked, CanopyAIAccess.shared.phone == .missing {
                        Text("You’ve used your \(CanopyAIAccess.freeUses) free tries.").foregroundStyle(Canopy.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Canopy.secondary)
                        .frame(width: 44, height: 44)
                        .background(Self.faint, in: .circle)
                        .contentShape(.circle)
                }
                .canopyTap(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.bottom, 20)

            CanopyStackingRow(spacing: 10, stackedSpacing: 10) {
                ForEach(CanopyAIPlan.allCases) { tile($0) }
            }
            .sensoryFeedback(.selection, trigger: plan)

            Button {
                Task { await purchase() }
            } label: {
                Text(isBusy ? "Please wait…" : "Subscribe").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .canopyTap(.glassProminent)
            .tint(Canopy.button)
            .padding(.top, 16)
            .disabled(isBusy || (selectedProduct == nil && !CanopyStoreKit.isPreview))

            if trialEligible, let offer = selectedProduct?.subscription?.introductoryOffer,
               offer.paymentMode == .freeTrial, offer.period.unit == .week, offer.period.value == 1 {
                Text("One week free for eligible subscribers, then \(selectedProduct?.displayPrice ?? "") per \(plan == .yearly ? "year" : "month").")
                    .font(.footnote).foregroundStyle(Canopy.secondary)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(Canopy.secondary) }
            if selectedProduct == nil && !isBusy && !CanopyStoreKit.isPreview {
                Button("Reload plans") { Task { await loadProducts() } }
            }
            Text("\(plan.renewal) until you cancel in the App Store.")
                .font(.footnote)
                .foregroundStyle(Canopy.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 14)
            CanopyStackingRow(spacing: 24, stackedAlignment: .center) {
                Button("Restore purchases") { Task { await restore() } }.disabled(isBusy)
                Link("Terms", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                Link("Privacy", destination: URL(string: "https://calorie-tracker-364e3.web.app/privacy")!)
            }
            .buttonStyle(.plain)
            .font(.footnote)
            .foregroundStyle(Canopy.pickedText)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .canopySheetFit()
        .task { await loadProducts() }
        .task(id: plan) { await updateEligibility() }
    }

    private func loadProducts() async {
        guard !CanopyStoreKit.isPreview else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            storeProducts = try await CanopyStoreKit.products()
            message = storeProducts.isEmpty ? "Plans are not available from the App Store yet." : nil
            await updateEligibility()
        } catch { message = "Could not load plans. Try again." }
    }

    private func updateEligibility() async {
        trialEligible = await selectedProduct?.subscription?.isEligibleForIntroOffer ?? false
    }

    private func purchase() async {
        guard !isBusy else { return }
        let access = CanopyAIAccess.shared
        if CanopyStoreKit.isPreview { access.previewSubscribe(to: plan); completed(); return }
        guard let product = selectedProduct else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            switch try await product.purchase() {
            case .success(let result):
                let transaction = try result.payloadValue
                CanopyStoreKit.latestPurchase = result.jwsRepresentation
                if await access.refreshAccess(force: true), case .subscribed = access.plan {
                    await transaction.finish()
                    completed()
                } else { message = "Apple received the purchase. We're waiting to confirm access. Try Restore purchases." }
            case .pending: message = "Purchase pending Apple approval."
            case .userCancelled: break
            @unknown default: message = "Unable to confirm purchase."
            }
        } catch { message = "Could not complete the purchase. Please try again or restore purchases." }
    }

    private func restore() async {
        guard !isBusy, !CanopyStoreKit.isPreview else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            if try await CanopyAIAccess.shared.restorePurchases() { completed() }
            else { message = "No active subscription found." }
        } catch { message = "Could not restore purchases. Try again." }
    }

    private func completed() {
        Haptics.notification(.success)
        onSubscribe()
        dismiss()
    }

    private func tile(_ option: CanopyAIPlan) -> some View {
        let isPicked = plan == option
        return Button { withAnimation(.snappy(duration: 0.2)) { plan = option } } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(option.rawValue).font(.subheadline)
                Text(storeProducts.first(where: { $0.id == CanopyStoreKit.productID(option) })?.displayPrice ?? (CanopyStoreKit.isPreview ? option.price : "—"))
                    .font(.title2.weight(.semibold)).monospacedDigit()
                Text(CanopyStoreKit.isPreview ? option.detail : (option == .yearly ? "Billed annually" : "Billed monthly"))
                    .font(.subheadline).foregroundStyle(Canopy.secondary)
            }
            .foregroundStyle(Canopy.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(isPicked ? Canopy.picked : Self.faint, in: .rect(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Canopy.accent, lineWidth: isPicked ? 2 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// Something to know about AI, shown over whatever is on screen.
enum CanopyAINotice: Identifiable {
    /// The free estimates ran out, and this iPhone has started on its own. Shown once, ever.
    case moved(redo: () -> Void)
    case ended
    case turnOn
    case update
    case unreadableLabel(retake: () -> Void, type: () -> Void)
    case unreadableNumbers(type: () -> Void, describe: () -> Void)
    case unclearPhoto(describe: () -> Void, retake: () -> Void)

    var id: String {
        switch self {
        case .moved: "moved"
        case .ended: "ended"
        case .turnOn: "turnOn"
        case .update: "update"
        case .unreadableLabel: "label"
        case .unreadableNumbers: "numbers"
        case .unclearPhoto: "photo"
        }
    }
}

/// A short message with one thing to do and a way past it.
struct CanopyAINoticeSheet: View {
    let notice: CanopyAINotice
    @State private var showsPlans = false
    @Environment(\.dismiss) private var dismiss

    private var redo: () -> Void {
        if case let .moved(redo) = notice { redo } else { {} }
    }

    var body: some View {
        if showsPlans {
            CanopySubscribeSheet(lock: .settings, onSubscribe: redo)
        } else {
            let used = "You’ve used your \(CanopyAIAccess.freeUses) free \(CanopyPro.estimates)."
            let plans = { withAnimation(.snappy) { showsPlans = true } }
            switch notice {
            case .moved:
                page("Estimates now run on this iPhone", "\(used) Photos and described meals still work for free, but they’ll be less accurate.",
                     "Get \(CanopyPro.estimates)", plans, "Keep using free")
            case .ended:
                page("Your AI subscription ended", CanopyAIAccess.shared.usesPhone
                        ? "Photos and described meals still work for free on this iPhone, but they’ll be less accurate."
                        : "Everything you logged is still here. Search, barcodes and your own foods still work.",
                     "See plans", plans, "Not now")
            case .turnOn:
                page("Turn on Apple Intelligence", "\(used) Free estimates need Apple Intelligence, which you can turn on in iOS Settings.",
                     "Get \(CanopyPro.estimates)", plans, "Not now")
            case .update:
                page("Update to iOS 27", "\(used) After you update in iOS Settings, this iPhone can make free estimates of its own.",
                     "Get \(CanopyPro.estimates)", plans, "Not now")
            case let .unreadableLabel(retake, type):
                page("Couldn’t read this label", "Hold the phone closer, with the label flat and in good light.",
                     "Take another photo", { leave(for: retake) }, "Type it in") { leave(for: type) }
            case let .unreadableNumbers(type, describe):
                page("Couldn’t read these numbers", "Type them in, or describe the meal.",
                     "Type it in", { leave(for: type) }, "Describe it") { leave(for: describe) }
            case let .unclearPhoto(describe, retake):
                page("Couldn’t tell what this is", "Try describing the meal, or take a photo from closer up.",
                     "Describe it", { leave(for: describe) }, "Take another photo") { leave(for: retake) }
            }
        }
    }

    /// What comes next may open over the app too, which waits for this to be gone.
    private func leave(for next: @escaping () -> Void) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            next()
        }
    }

    private func page(
        _ title: String, _ detail: String, _ main: String, _ onMain: @escaping () -> Void, _ other: String, onOther: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Canopy.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .foregroundStyle(Canopy.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.bottom, 22)
            Button(action: onMain) {
                Text(main).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .canopyTap(.glassProminent)
            .tint(Canopy.button)
            Button { if let onOther { onOther() } else { dismiss() } } label: {
                Text(other).font(.headline).foregroundStyle(Canopy.pickedText).frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(.rect)
            }
            .canopyTap(.plain)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.top, 32)
        .canopySheetFit()
    }
}

// MARK: - Pieces

/// The end of a button that uses AI: how many Pro estimates are left, or a lock where nothing works without one.
struct CanopyAIStatus: View {
    var body: some View {
        let access = CanopyAIAccess.shared
        if let text = access.leftText {
            Text(text).font(.subheadline).monospacedDigit().foregroundStyle(Canopy.secondary)
        } else if access.isLocked {
            Image(systemName: "lock.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Canopy.secondary)
                .accessibilityLabel("Needs a subscription")
        }
    }
}

/// Where numbers came from, when it was this iPhone and not the server.
enum CanopyPhoneSource {
    case label, screenshot, estimate
}

/// Says that this iPhone made the numbers, and how to get better ones.
struct CanopyPhoneSourceRow: View {
    let source: CanopyPhoneSource
    /// Gets a Pro estimate of the same food, once subscribed.
    var onSubscribe: () -> Void = {}
    @State private var asking: CanopyAILock?

    var body: some View {
        switch source {
        case .label, .screenshot:
            CanopyRow(source == .label ? "Read from the label" : "Read from the screenshot", symbol: "iphone")
        case .estimate:
            let isUpgrade = CanopyAIAccess.shared.freeLeft == 0
            CanopyStackingRow(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Estimated on this iPhone").foregroundStyle(Canopy.ink)
                    Text("Less accurate, so check the amounts").font(.subheadline).foregroundStyle(Canopy.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if isUpgrade {
                    Button("See plans") { asking = .settings }
                        .canopyTap(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Canopy.accent)
                }
            }
            .canopySheet(item: $asking) { CanopySubscribeSheet(lock: $0, onSubscribe: onSubscribe) }
        }
    }
}

extension View {
    /// Asks for a subscription, or for Apple Intelligence where turning it on is enough.
    func canopySubscribeSheet(_ lock: Binding<CanopyAILock?>) -> some View {
        canopySheet(item: lock) { lock in
            if lock != .settings, CanopyAIAccess.shared.isLocked, CanopyAIAccess.shared.phone == .turnedOff {
                CanopyAINoticeSheet(notice: .turnOn)
            } else if lock != .settings, CanopyAIAccess.shared.isLocked, CanopyAIAccess.shared.phone == .needsUpdate {
                CanopyAINoticeSheet(notice: .update)
            } else {
                CanopySubscribeSheet(lock: lock)
            }
        }
    }

    func canopyAINotice(_ notice: Binding<CanopyAINotice?>) -> some View {
        canopySheet(item: notice) { CanopyAINoticeSheet(notice: $0) }
    }

    /// Makes a sheet as tall as what's in it.
    func canopySheetFit() -> some View { modifier(CanopySheetFit()) }
}

private struct CanopySheetFit: ViewModifier {
    @State private var height: CGFloat = 400
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height)])
    }
}
