import Foundation
import Supabase
import Testing
@testable import Crease

/// Someone who runs a shop may read every order placed there. The customer app
/// must still ask only for their own: other people's orders showed up in a shop
/// owner's Activity tab, with a Lock Screen card that could not book
/// (owner, 2026-12-30).
@MainActor
@Suite(.serialized)
struct OwnOrdersTests {
    private let me = UUID()

    private func store() -> OrderStore {
        OrderRequests.seen.withLock { $0 = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OrderRequests.self]
        let client = SupabaseClient(
            supabaseURL: URL(string: "https://example.invalid")!, supabaseKey: "test",
            options: .init(auth: .init(storage: NoStorage()),
                           global: .init(session: URLSession(configuration: configuration))))
        return OrderStore(client: client, userId: me)
    }

    private func expectOnlyMine(_ count: Int) {
        let asked = OrderRequests.seen.withLock { $0 }.filter { $0.path == "/rest/v1/orders" }
        #expect(asked.count == count)
        for url in asked {
            let filters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let mine = filters.first { $0.name == "customer_id" }?.value?.lowercased()
            #expect(mine == "eq.\(me.uuidString.lowercased())", "\(url)")
        }
    }

    @Test func theOrderListAsksOnlyForMyOrders() async {
        await store().loadOrders()
        expectOnlyMine(2)   // in progress, and past
    }

    @Test func myDataExportHoldsOnlyMyOrders() async throws {
        let file = try await store().exportAccountData()
        try? FileManager.default.removeItem(at: file)
        expectOnlyMine(1)
    }

    @Test func aRefusedOrderIsToldApartFromABadConnection() {
        #expect(DispatchAPI.Failure(message: "Order not found.", status: 404).isNotFound)
        #expect(!DispatchAPI.Failure(message: "Try again.", status: 502).isNotFound)
        #expect(!DispatchAPI.Failure(message: "The app is not configured to reach Crease.").isNotFound)
    }
}

private struct NoStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}

/// Answers every request with an empty list and remembers what was asked.
private final class OrderRequests: URLProtocol, @unchecked Sendable {
    static let seen = Locked<[URL]>([])

    final class Locked<Value>: @unchecked Sendable {
        private var value: Value
        private let lock = NSLock()
        init(_ value: Value) { self.value = value }
        func withLock<T>(_ body: (inout Value) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&value) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.seen.withLock { $0.append(url) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                             headerFields: ["Content-Type": "application/json"])!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
