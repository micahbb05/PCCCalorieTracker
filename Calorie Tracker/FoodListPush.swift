import Foundation
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif

/// Hears from the server when a new food list is out. The pushes show nothing, so they need no permission.
/// Everyone listens to the same topic, and nothing about the person is sent.
final class FoodListPush: NSObject {
    static let shared = FoodListPush()

    /// The server has the same name in `FOOD_LIST_TOPIC`.
    nonisolated static let topic = "food-list-\(CommonFoodsUpdate.format)"
    private nonisolated static let joinedKey = "foodListPushJoined"

    /// After Firebase is set up and before asking Apple for a push token.
    func start() {
        #if canImport(FirebaseMessaging)
        Messaging.messaging().delegate = self
        #endif
    }

    /// Firebase needs Apple's token handed over, because `FirebaseAppDelegateProxyEnabled` is off to leave
    /// the app's other pushes alone.
    func registered(with token: Data) {
        #if canImport(FirebaseMessaging)
        Messaging.messaging().apnsToken = token
        #endif
    }
}

#if canImport(FirebaseMessaging)
extension FoodListPush: MessagingDelegate {
    /// At every launch, and when the token changes.
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken else { return }
        let joined = Self.topic + " " + fcmToken
        guard UserDefaults.standard.string(forKey: Self.joinedKey) != joined else { return }
        messaging.subscribe(toTopic: Self.topic) { error in
            // Tried again at the next launch. The daily check works meanwhile.
            if error == nil { UserDefaults.standard.set(joined, forKey: Self.joinedKey) }
        }
    }
}
#endif
