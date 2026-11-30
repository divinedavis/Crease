import Foundation

/// The app's own links into an order: what the widget, the Live Activity, the
/// Control Center control and the Siri intents hand the app.
///
///     crease://order/<uuid>     one order
///     crease://order/current    whichever order is current (see OrderGlance)
///     crease://book             start a new pickup
///
/// A link is only a request. The id inside it comes from outside the app (any
/// app or web page can open a crease:// URL), so it is parsed strictly here and
/// then opened only if it is one of the signed-in customer's own orders —
/// MainTabView.openTappedOrder looks it up in the list RLS gave this customer
/// and does nothing when it is not there.
enum OrderLink: Equatable, Sendable {
    case order(UUID)
    case current
    case book

    static let scheme = "crease"

    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              // Nothing legitimate is longer; refuse rather than parse junk.
              url.absoluteString.count <= 80
        else { return nil }
        let host = url.host?.lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }
        switch (host, parts.count) {
        case ("book", 0):
            self = .book
        case ("order", 1) where parts[0].lowercased() == "current":
            self = .current
        case ("order", 1):
            guard let id = UUID(uuidString: parts[0]) else { return nil }
            self = .order(id)
        default:
            return nil
        }
    }

    var url: URL {
        switch self {
        case let .order(id): URL(string: "crease://order/\(id.uuidString.lowercased())")!
        case .current: URL(string: "crease://order/current")!
        case .book: URL(string: "crease://book")!
        }
    }
}

/// Links asked for by an intent that may run before the app has a screen to
/// open them on. The app installs `handler` at launch; until then (or in the
/// widget extension, where there is no app) a request waits in `pending`.
@MainActor
enum OrderLinkRequests {
    static var handler: ((OrderLink) -> Void)? {
        didSet {
            if let link = pending, let handler {
                pending = nil
                handler(link)
            }
        }
    }

    private(set) static var pending: OrderLink?

    static func post(_ link: OrderLink) {
        if let handler { handler(link) } else { pending = link }
    }
}
