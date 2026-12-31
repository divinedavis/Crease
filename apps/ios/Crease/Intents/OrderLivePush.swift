import ActivityKit
import Foundation
import OSLog

private let log = Logger(subsystem: "com.divinedavis.crease", category: "surfaces")

/// Tells the dispatcher how to reach this phone's live notifications, so they
/// start and move while Crease is closed.
///
/// Two tokens: one per phone that lets a card be started (iOS 17.2), one per
/// card that lets it be moved. Neither is sent while the app lock is on or
/// nobody is signed in, and both are withdrawn when either becomes true.
@MainActor
enum OrderLivePush {
    typealias Card = OrderLiveActivities.Card

    private weak static var session: Session?
    private static var allowed = !AppLock.isOn
    /// Accepted by the service since launch.
    private static var sent = Set<String>()
    private static var following = Set<String>()

    private struct Registration: Encodable {
        let kind: String
        let token: String
        let environment: String
        let orderId: String?
    }

    private struct Forgotten: Encodable { let tokens: [String] }

    /// At every launch, including one in the background to deliver a card.
    static func start() {
        for card in Card.activities { follow(card) }
        Task {
            for await card in Card.activityUpdates { follow(card) }
        }
        if #available(iOS 17.2, *) {
            Task {
                for await token in Card.pushToStartTokenUpdates { await send(token, for: nil) }
            }
        }
    }

    static func customerSignedIn(_ session: Session) {
        self.session = session
        registerAll()
    }

    static func customerSignedOut() {
        session = nil
        sent = []
    }

    /// The app lock changed: order details stay inside the app while it is on.
    static func allow(_ on: Bool) {
        guard on != allowed else { return }
        allowed = on
        if on {
            registerAll()
        } else {
            Task { await forget(accessToken: await accessToken()) }
        }
    }

    static func follow(_ card: Card) {
        // Started for someone who has since signed out or locked the app.
        guard allowed, OrderDirectory.isSignedIn else {
            Task { await card.end(nil, dismissalPolicy: .immediate) }
            return
        }
        guard following.insert(card.id).inserted else { return }
        Task {
            if let token = card.pushToken { await send(token, for: card.attributes.orderId) }
            for await token in card.pushTokenUpdates { await send(token, for: card.attributes.orderId) }
        }
    }

    private static func registerAll() {
        Task {
            if #available(iOS 17.2, *), let token = Card.pushToStartToken { await send(token, for: nil) }
            for card in Card.activities {
                if let token = card.pushToken { await send(token, for: card.attributes.orderId) }
            }
        }
    }

    private static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    private static func send(_ token: Data, for orderId: UUID?) async {
        #if DEBUG
        // The dispatcher would push the order's real state over the test's.
        if UITestTrip.isOn { return }
        #endif
        let token = hex(token)
        guard allowed, OrderDirectory.isSignedIn, !sent.contains(token), let access = await accessToken() else { return }
        do {
            _ = try await DispatchAPI(accessToken: access).post(
                "/v1/me/live-tokens",
                body: Registration(kind: orderId == nil ? "start" : "update", token: token,
                                   environment: PushRegistrar.apsEnvironment,
                                   orderId: orderId?.uuidString.lowercased()),
                as: DispatchAPI.Ack.self)
            sent.insert(token)
        } catch {
            // Not recorded, so the next launch or token retries it.
            log.error("live token not registered: \(error.localizedDescription, privacy: .public)")
            // The service would never move or end this card, so nor should it stay.
            if let orderId, (error as? DispatchAPI.Failure)?.isNotFound == true {
                for card in Card.activities where card.attributes.orderId == orderId {
                    await card.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
    }

    /// Best effort, and quick: signing out must not wait on a bad connection.
    static func forget(accessToken: String?) async {
        var tokens = Card.activities.compactMap(\.pushToken).map(hex)
        if #available(iOS 17.2, *), let start = Card.pushToStartToken { tokens.append(hex(start)) }
        sent = []
        guard let accessToken, !tokens.isEmpty else { return }
        let request = Task {
            _ = try? await DispatchAPI(accessToken: accessToken).post(
                "/v1/me/live-tokens/forget", body: Forgotten(tokens: tokens), as: DispatchAPI.Ack.self)
        }
        let timeout = Task { try? await Task.sleep(for: .seconds(4)); request.cancel() }
        await request.value
        timeout.cancel()
    }

    /// The signed-in customer's token. Woken in the background there may be no
    /// screen and so no Session yet; one is made just long enough to read it.
    static func accessToken() async -> String? {
        guard OrderDirectory.isSignedIn else { return nil }
        let session = session ?? Session()
        return try? await session.client.auth.session.accessToken
    }
}
