import CoreLocation
import Foundation
import OSLog
import Supabase
import SwiftUI

/// Reads and writes orders for the signed-in customer.
///
/// Every query here runs under the customer's own JWT, so RLS decides what may
/// be read. For orders that is not the same as "mine": someone who also runs a
/// shop may read every order placed there, so orders are only ever read
/// through `myOrders`. Writes that move money or dispatch a courier are not here
/// at all: those go through the dispatch service, which holds the only
/// credentials that can do them.
@MainActor
final class OrderStore: ObservableObject {
    @Published private(set) var orders: [Order] = []
    @Published private(set) var cleaners: [Cleaner] = []
    @Published private(set) var addresses: [Address] = []
    /// The signed-in customer's own row. Only the contact number is read from
    /// it today — checkout needs a number a courier can dial, and the profile
    /// is where that lives rather than on every order.
    @Published private(set) var profile: Profile?
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    private let client: SupabaseClient
    /// Whose orders these are; keys the on-disk cache.
    @Published private var userId: UUID?
    /// Nobody is signed in: shops and prices load, anything of a customer's
    /// own does not exist and is not asked for.
    var isGuest: Bool { userId == nil }
    private var channel: RealtimeChannelV2?
    /// The one task listening to both tables, and the refetch it has queued.
    private var watcher: Task<Void, Never>?
    private var pendingReload: Task<Void, Never>?
    /// Orders a burst of realtime events touched, refetched together.
    private var changedOrderIds: Set<UUID> = []
    /// An event that could not be pinned to one order: refetch everything.
    private var needsFullReload = false

    init(client: SupabaseClient, userId: UUID? = nil) {
        self.client = client
        self.userId = userId
        // Draw the last known list straight away; loadAll() refreshes it.
        if let userId, let cached = OrderCache.load(for: userId) {
            Perf.event("Orders drawn from cache")
            orders = cached.orders
            cleaners = cached.cleaners
            addresses = cached.addresses
        }
    }

    /// A guest signed in, mid-booking or not. Everything they had on screen
    /// stays; their own orders and places join it.
    func signedIn(as id: UUID) async {
        userId = id
        await loadAll()
        await startWatching()
    }

    private func saveCache() {
        guard let userId else { return }
        OrderCache.save(OrderCache(orders: orders, cleaners: cleaners, addresses: addresses, savedAt: Date()), for: userId)
    }

    /// The signed-in customer's access token, refreshed if needed.
    func accessToken() async throws -> String {
        try await client.auth.session.accessToken
    }

    private static let orderSelect = """
    id, short_code, status, service_tier, estimate_subtotal_cents, subtotal_cents, total_cents,
    delivery_fee_cents, service_fee_cents, pickup_window_start, pickup_window_end,
    return_window_start, return_window_end, pickup_spot, return_spot, estimated_ready_at, ready_at,
    customer_notes, cleaner_notes, customer_item_count, cleaner_item_count, created_at,
    cleaner:cleaners(id, name, phone, line1, city, state, turnaround_hours, lat, lng),
    address:addresses(id, label, line1, line2, city, state, postal_code, access_notes, lat, lng),
    order_items(id, label, quantity, unit_price_cents),
    delivery_legs(id, leg, status, provider, courier_name, courier_phone, courier_vehicle,
                  tracking_url, dropoff_pincode, picked_up_at, completed_at)
    """

    func loadAll() async {
        isLoading = true
        defer { isLoading = false }
        async let o: () = loadOrders()
        async let c: () = loadCleaners()
        async let a: () = loadAddresses()
        async let p: () = loadProfile()
        _ = await (o, c, a, p)
        saveCache()
    }

    /// The statuses that put an order in the past — the mirror of
    /// `OrderStatus.isActive`, which is what OrdersView splits the list on.
    private static let closedStatuses = OrderStatus.allCases
        .filter { !$0.isActive }
        .map(\.rawValue)

    /// How far back "Past orders" goes. A regular customer accumulates
    /// hundreds, every one of them dragging its cleaner, address, items and
    /// legs along, and the screen shows them as one-line rows nobody scrolls
    /// to the bottom of.
    private static let historyLimit = 25

    /// Two queries rather than one, because they want opposite things.
    ///
    /// Everything still in flight has to be here whatever its age — an order
    /// stuck at the shop for a month is the one the customer opens the app for,
    /// and a plain `.limit()` on a single query is exactly what would drop it.
    /// Finished orders are history, so they get a ceiling.
    func loadOrders() async {
        await Perf.measure("Load orders") { await fetchOrders() }
    }

    /// This customer's own orders. A shop owner's session can also read their
    /// shop's, and without this filter other people's orders sat in the owner's
    /// Activity tab, with a Lock Screen card whose buttons the server refused
    /// (2026-12-30).
    private func myOrders(_ columns: String, _ userId: UUID) -> PostgrestFilterBuilder {
        client.from("orders").select(columns).eq("customer_id", value: userId)
    }

    private func fetchOrders() async {
        guard let userId else { return }
        do {
            async let open: [Order] = myOrders(Self.orderSelect, userId)
                .notIn("status", values: Self.closedStatuses)
                .order("created_at", ascending: false)
                .execute()
                .value
            async let history: [Order] = myOrders(Self.orderSelect, userId)
                .in("status", values: Self.closedStatuses)
                .order("created_at", ascending: false)
                .limit(Self.historyLimit)
                .execute()
                .value
            let (active, past) = try await (open, history)
            orders = (active + past).sorted { $0.createdAt > $1.createdAt }
            saveCache()
        } catch {
            // The message the customer sees says nothing about why, and nothing
            // else recorded it either — an Orders screen that fails to decode
            // one field looks exactly like an account with no orders, which is
            // how a demo account with three of them photographed as empty.
            Logger(subsystem: "com.divinedavis.crease", category: "orders")
                .error("loadOrders failed: \(String(describing: error), privacy: .public)")
            errorMessage = "Couldn't load your orders."
        }
    }

    func loadCleaners() async {
        cleaners = (try? await client
            .from("cleaners")
            .select("id, name, phone, line1, city, state, turnaround_hours, lat, lng, notes_language")
            .eq("active", value: true)
            .order("name")
            .execute()
            .value) ?? []
    }

    func loadAddresses() async {
        guard !isGuest else { return }
        addresses = (try? await client
            .from("addresses")
            .select("id, label, line1, line2, city, state, postal_code, access_notes, lat, lng")
            .order("created_at")
            .execute()
            .value) ?? []
    }

    /// The customer's own profile row.
    ///
    /// Scoped by RLS rather than by a filter — `profiles_self` is `id =
    /// auth.uid()`, so this select can only ever return one row, and asking for
    /// it by id would be belt on top of the braces.
    ///
    /// A failed fetch leaves whatever we already had. `try?` into `?? []` used
    /// to flatten a dropped connection into an empty result and write nil over
    /// a profile that had loaded fine a minute earlier — so checkout, which
    /// refetches every time it opens, answered one bad round trip by forgetting
    /// the customer's phone number and asking for it again. An empty result
    /// that the server actually returned is still authoritative: it is what
    /// signing out looks like.
    func loadProfile() async {
        guard !isGuest else { return }
        do {
            let rows: [Profile] = try await client
                .from("profiles")
                .select("id, full_name, phone")
                .limit(1)
                .execute()
                .value
            profile = rows.first
        } catch {
            Logger(subsystem: "com.divinedavis.crease", category: "orders")
                .error("loadProfile failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Save the number a courier dials from the doorstep.
    ///
    /// Stored as digits with a leading `+1`, not as the customer typed it: the
    /// dispatcher hands this to a carrier API that wants E.164, and a string
    /// with brackets and dashes in it is a driver who cannot call.
    ///
    /// `phone` is one of the four columns migration 0032 left client-writable
    /// after revoking the full-table UPDATE grant, so this is the whole of what
    /// this call is allowed to touch — a request that tried for anything else
    /// would be refused by the grant, not by this code.
    @discardableResult
    func saveContactPhone(_ entered: String) async -> Bool {
        let digits = entered.filter(\.isNumber)
        let local = digits.count == 11 && digits.hasPrefix("1") ? String(digits.dropFirst()) : digits
        guard local.count == 10 else { return false }
        let e164 = "+1\(local)"

        struct Patch: Encodable { let phone: String }
        do {
            // Filtered by the customer's own id, and not because RLS needs the
            // help — `profiles_self` already scopes this to one row. PostgREST
            // refuses an UPDATE that carries no WHERE clause at all (error
            // 21000), so the unfiltered version of this call never wrote
            // anything: every number anyone typed came back "Couldn't save that
            // number", and the courier rows stayed on "Add a phone number"
            // forever. The policy is still what decides whose row this is — an
            // id belonging to somebody else matches nothing.
            let userId = try await client.auth.session.user.id
            let saved: Profile = try await client
                .from("profiles")
                .update(Patch(phone: e164))
                .eq("id", value: userId)
                .select("id, full_name, phone")
                .single()
                .execute()
                .value
            profile = saved
            return true
        } catch {
            return false
        }
    }

    /// The chosen shop's own price list.
    ///
    /// Fetched per shop and never cached across shops: these are the prices the
    /// customer is about to be quoted, and showing one shop's shirt price under
    /// another shop's name is the one mistake a marketplace cannot make.
    func serviceMenu(for cleanerId: UUID) async -> [ServiceItem] {
        (try? await client
            .from("service_items")
            .select("id, code, label, unit_price_cents, service_type, unit, minimum_units")
            .eq("cleaner_id", value: cleanerId)
            .eq("active", value: true)
            .order("sort_order")
            .execute()
            .value) ?? []
    }

    /// Send the customer's own declaration of what is in the bag.
    ///
    /// Replaces rather than appends: a customer who backs out and re-picks must
    /// not have both attempts arrive at the counter. Writable only while the
    /// order is a draft — RLS and the validate trigger both say so, and the
    /// trigger also pins every price to the shop's published one, so nothing
    /// here is taken on trust.
    ///
    /// A failure is not fatal to the booking. The estimate is already on the
    /// order, the hold is sized from it, and the shop counts the bag anyway —
    /// losing the itemised list costs the counter a head start, not the order.
    /// Attach the customer's photos to an order, after it exists.
    ///
    /// Private bucket, path `<order_id>/<n>-<kind>.jpg`; migration 0049 lets
    /// only this customer add them (never replace or delete) and only this
    /// customer and the order's shop read them. Best effort: a photo that
    /// fails to upload costs the custody record a picture, not the booking.
    /// Returns how many landed.
    @discardableResult
    func uploadOrderPhotos(orderId: UUID, photos: [OrderPhoto]) async -> Int {
        var landed = 0
        for (index, photo) in photos.prefix(OrderPhoto.maxPerOrder).enumerated() {
            guard let jpeg = photo.image.uploadJPEG() else { continue }
            let path = "\(orderId.uuidString.lowercased())/\(index + 1)-\(photo.kind.rawValue).jpg"
            do {
                try await client.storage.from(OrderPhoto.bucket).upload(
                    path,
                    data: jpeg,
                    options: FileOptions(contentType: "image/jpeg", upsert: false)
                )
                landed += 1
            } catch {
                continue
            }
        }
        return landed
    }

    @discardableResult
    func replaceDeclaredItems(orderId: UUID, lines: [(item: ServiceItem, entered: Double)]) async -> Bool {
        struct NewLine: Encodable {
            let order_id: UUID
            let service_item_id: UUID
            let label: String
            let quantity: Double
            let unit_price_cents: Int
        }

        do {
            try await client.from("order_items").delete().eq("order_id", value: orderId).execute()
            let rows = lines
                .filter { $0.entered > 0 }
                .map {
                    NewLine(
                        order_id: orderId,
                        service_item_id: $0.item.id,
                        label: $0.item.label,
                        // What they will be billed for, not what they typed: a
                        // bag under the shop's weight floor bills at the floor,
                        // and the estimate they just agreed to says so.
                        quantity: ServicePricing.billableUnits($0.item, entered: $0.entered),
                        unit_price_cents: $0.item.unitPriceCents
                    )
                }
            guard !rows.isEmpty else { return true }
            try await client.from("order_items").insert(rows).execute()
            return true
        } catch {
            return false
        }
    }

    struct NewAddress: Encodable {
        let user_id: UUID
        let label: String?
        let line1: String
        let city: String
        let state: String
        let postal_code: String
        let access_notes: String?
        // Stored so a saved address never has to be re-geocoded, and so the
        // point the customer confirmed on the map is the point a courier gets.
        var lat: Double? = nil
        var lng: Double? = nil
    }

    func addAddress(_ draft: NewAddress) async -> Address? {
        do {
            let saved: Address = try await client
                .from("addresses")
                .insert(draft)
                .select("id, label, line1, line2, city, state, postal_code, access_notes, lat, lng")
                .single()
                .execute()
                .value
            addresses.append(saved)
            return saved
        } catch {
            errorMessage = "Couldn't save that address."
            return nil
        }
    }

    /// Fold a correction back into the address the customer already has saved.
    ///
    /// Checkout can move the pin and rewrite the door instructions, and a
    /// booking that reuses a saved row would otherwise throw both away: the
    /// courier is sent to the old point with the old note, and the correction
    /// looks to the customer like it was accepted. Sent as an explicit null
    /// when the note is cleared — a deleted instruction has to actually delete.
    @discardableResult
    func updateAddressDetails(
        id: UUID,
        accessNotes: String?,
        lat: Double?,
        lng: Double?
    ) async -> Bool {
        struct Patch: Encodable {
            let access_notes: String?
            let lat: Double?
            let lng: Double?
            enum CodingKeys: String, CodingKey { case access_notes, lat, lng }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(access_notes, forKey: .access_notes)
                try c.encodeIfPresent(lat, forKey: .lat)
                try c.encodeIfPresent(lng, forKey: .lng)
            }
        }
        do {
            let saved: Address = try await client
                .from("addresses")
                .update(Patch(access_notes: accessNotes, lat: lat, lng: lng))
                .eq("id", value: id)
                .select("id, label, line1, line2, city, state, postal_code, access_notes, lat, lng")
                .single()
                .execute()
                .value
            if let index = addresses.firstIndex(where: { $0.id == saved.id }) {
                addresses[index] = saved
            }
            return true
        } catch {
            return false
        }
    }

    struct NewOrder: Encodable {
        let customer_id: UUID
        let cleaner_id: UUID
        let address_id: UUID
        let status: String
        let estimate_subtotal_cents: Int
        /// What Crease charges. This is the whole price of an order — the
        /// cleaning is settled with the shop.
        var delivery_fee_cents: Int = 0
        var service_tier: String = "round_trip"
        /// Dry cleaning, laundry by the pound, or a press. Decides the shop's
        /// turnaround and which half of their price list the order is allowed
        /// to draw its lines from.
        var service_type: String = "dry_clean"
        let pickup_window_start: Date
        let pickup_window_end: Date
        let customer_notes: String?
        /// How many pieces they say are in the bag. Optional — nil is encoded
        /// as an absent key, so an uncounted bag stays null rather than zero.
        var customer_item_count: Int? = nil
        /// The photo weight estimate the customer accepted, and how it was
        /// made ('container' or 'lidar'), so counter weigh-ins can calibrate it.
        var weight_estimate_lb: Double? = nil
        var weight_estimate_method: String? = nil
    }

    /// The customer's own bag count, editable for as long as the row is still
    /// a draft. A retried payment reuses the draft row, and the number typed
    /// on this attempt should win over the one from the abandoned attempt —
    /// including clearing it, which is why nil is encoded as an explicit null.
    func setCustomerItemCount(orderId: UUID, count: Int?) async {
        struct Patch: Encodable {
            let customer_item_count: Int?
            enum CodingKeys: String, CodingKey { case customer_item_count }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(customer_item_count, forKey: .customer_item_count)
            }
        }
        _ = try? await client
            .from("orders")
            .update(Patch(customer_item_count: count))
            .eq("id", value: orderId)
            .execute()
    }

    func createOrder(_ draft: NewOrder) async -> Order? {
        do {
            let created: Order = try await client
                .from("orders")
                .insert(draft)
                .select(Self.orderSelect)
                .single()
                .execute()
                .value
            orders.insert(created, at: 0)
            return created
        } catch {
            errorMessage = "Couldn't schedule that pickup."
            return nil
        }
    }

    /// The typical wait for a courier near a door: the middle wait of recent
    /// real pickups within a mile (dispatch's /v1/me/pickup-wait). Nil `minutes`
    /// when there are too few trips nearby to say; screens then show the tier's
    /// own estimate.
    struct AreaWait: Equatable {
        let point: PinPoint
        let minutes: Int?
    }
    @Published private(set) var areaWait: AreaWait?

    private struct AreaWaitAnswer: Decodable { let minutes: Int? }

    func loadPickupWait(at coordinate: CLLocationCoordinate2D) async {
        let point = PinPoint(coordinate)
        guard areaWait?.point != point else { return }
        let path = String(format: "/v1/me/pickup-wait?lat=%.5f&lng=%.5f", coordinate.latitude, coordinate.longitude)
        let answer = try? await DispatchAPI(accessToken: try await accessToken()).get(path, as: AreaWaitAnswer.self)
        // A failed lookup is remembered as "nothing to say" too, so a screen
        // that redraws does not ask again for the same door.
        areaWait = AreaWait(point: point, minutes: answer?.minutes)
    }

    /// Minutes until a courier reaches `coordinate` on a tier that sends one:
    /// the area's typical wait once known, else the tier's estimate.
    func pickupWaitMinutes(near coordinate: CLLocationCoordinate2D, tierEstimate: Int?) -> Int? {
        Self.waitMinutes(area: areaWait, at: PinPoint(coordinate), tierEstimate: tierEstimate)
    }

    nonisolated static func waitMinutes(area: AreaWait?, at point: PinPoint, tierEstimate: Int?) -> Int? {
        guard let tierEstimate else { return nil }
        if let area, area.point == point, let minutes = area.minutes { return minutes }
        return tierEstimate
    }

    /// The shop a booking from here starts on (BookPickupView picks the same).
    func nearestShop(to point: CLLocationCoordinate2D) -> CLLocationCoordinate2D? {
        cleaners.min {
            ($0.milesFrom(point) ?? .greatestFiniteMagnitude) < ($1.milesFrom(point) ?? .greatestFiniteMagnitude)
        }?.coordinate
    }

    private struct ReturnWindow: Encodable {
        let start: Date
        let end: Date
        let spot: MeetingSpot?
    }

    /// Ask the dispatcher to book the return courier for the window the
    /// customer chose.
    ///
    /// The window used to be written straight to `orders` from here first.
    /// RLS lets a customer update their own order only at 'draft' or
    /// 'awaiting_approval', and this runs at 'ready' — so the write matched
    /// zero rows, reported no error, and the dispatch call that followed
    /// refused every time with "Choose a delivery time first." on a time that
    /// had been chosen. The service writes it now, with the one credential
    /// that is allowed to.
    func scheduleReturn(order: Order, start: Date, end: Date, spot: MeetingSpot? = nil) async -> String? {
        do {
            _ = try await DispatchAPI(accessToken: try await accessToken()).post(
                "/v1/me/orders/\(order.id.uuidString.lowercased())/dispatch-return",
                body: ReturnWindow(start: start, end: end, spot: spot),
                as: DispatchAPI.Ack.self
            )
            await loadOrders()
            return nil
        } catch {
            await loadOrders()
            return "We couldn't schedule your delivery. Please try again."
        }
    }

    /// Call off an order.
    ///
    /// Routed through the dispatch service rather than written directly: the
    /// couriers have to be cancelled with the carrier and the payment released
    /// or refunded, and neither of those is something a phone should be
    /// trusted to do. Flipping the status column here would leave a courier
    /// still en route and the customer still charged.
    /// Returns nil only when the order was called off and the whole fee came
    /// back. Anything else is a sentence the customer has to read: a refund
    /// still being processed, or money the service has deliberately kept.
    func cancel(order: Order) async -> String? {
        do {
            let ack = try await DispatchAPI(accessToken: try await accessToken()).post(
                "/v1/me/orders/\(order.id.uuidString.lowercased())/cancel",
                as: DispatchAPI.Ack.self
            )
            await loadOrders()
            if ack.refundPending == true {
                return ack.message
                    ?? "Your pickup is cancelled, but the refund is still being processed."
            }
            // A cancellation that costs money answers 200 exactly like a free
            // one. The service keeps the whole charge once the bag has been
            // collected and keeps a cancellation fee once a courier has been
            // assigned, and it says so in `message` — dropping that because
            // `refundPending` was false is how someone finds out they were
            // charged from their bank statement instead of from us.
            if ack.refunded == false || (ack.retainedCents ?? 0) > 0 {
                return ack.message
                    ?? "Your order is cancelled, but the courier fee has not been refunded. Contact support and we'll sort it out."
            }
            return nil
        } catch let failure as DispatchAPI.Failure {
            // "This order can no longer be cancelled. Please call the shop." is
            // the answer, not a transport hiccup. Replacing it with generic
            // retry advice sends someone back at a route that will refuse them
            // the same way every time, and hides the one instruction that would
            // get their bag sorted out. Only the reason the service wrote for a
            // customer is shown; its status-code fallback is not one.
            return failure.serverReason
                ?? "We couldn't cancel your order. Please try again or contact support."
        } catch {
            return "We couldn't cancel your order. Please try again or contact support."
        }
    }

    /// Customer accepts an intake total above what was authorized.
    ///
    /// Only records the decision; capturing the hold and charging the
    /// difference happens server-side, because the client must never be the
    /// thing that decides how much someone is charged.
    func approve(order: Order) async -> Bool {
        do {
            // Through the dispatcher, not by writing the row. Stamping
            // `approved_at` looked like it recorded the decision and did not:
            // nothing on the server ever read that column, so the hold was
            // never captured and the difference never charged. It could not
            // even fail visibly — the update matches zero rows once the shop
            // has moved the order on, and PostgREST answers 204, so the app
            // reported success for an approval that did nothing at all.
            _ = try await DispatchAPI(accessToken: try await accessToken()).post(
                "/v1/me/orders/\(order.id.uuidString.lowercased())/approve",
                as: DispatchAPI.Ack.self
            )
            await loadOrders()
            return true
        } catch let failure as DispatchAPI.Failure {
            // The service says whether this is worth retrying — a decline rolls
            // the order back to awaiting_approval, so the customer can fix
            // their card and try the same button again.
            errorMessage = failure.serverReason ?? "We couldn't take that payment. Please try again."
            return false
        } catch {
            errorMessage = "We couldn't take that payment. Please try again."
            return false
        }
    }

    /// Abandon a draft the customer has replaced with a different choice.
    ///
    /// Routed through the same cancel call they could make by hand, because
    /// that is what releases the PaymentIntent the old draft already minted.
    /// Marking the row cancelled from here would leave a live intent on Stripe
    /// with nothing pointing at it. Failure is not worth a message: the draft
    /// stays visible and cancellable on the list, which is where they would go
    /// to deal with it anyway.
    func discardDraft(orderId: UUID) async {
        _ = try? await DispatchAPI(accessToken: try await accessToken()).post(
            "/v1/me/orders/\(orderId.uuidString.lowercased())/cancel",
            as: DispatchAPI.Ack.self
        )
    }

    /// Everything this account holds, as a JSON file the customer can keep.
    ///
    /// Read through their own session and through `myOrders`, so a shop owner's
    /// file does not carry their customers' orders — the same rows the app
    /// already renders, without the shaping. `*` is
    /// deliberately not used on delivery_legs: that table also carries the
    /// courier's phone and live GPS, which the customer role is not granted,
    /// and asking for a column you cannot read fails the whole query.
    func exportAccountData() async throws -> URL {
        guard let userId else { throw CancellationError() }
        let profileRows = try await rawRows(client.from("profiles").select())
        let addressRows = try await rawRows(client.from("addresses").select().order("created_at"))
        let orderRows = try await rawRows(
            myOrders(Self.exportSelect, userId).order("created_at", ascending: false)
        )

        let export: [String: Any] = [
            "exported_at": ISO8601DateFormatter().string(from: Date()),
            "source": "Crease for iOS",
            // One row, so hand it over as an object rather than a list of one.
            "profile": (profileRows as? [Any])?.first ?? NSNull(),
            "addresses": addressRows,
            "orders": orderRows,
        ]

        let data = try JSONSerialization.data(
            withJSONObject: export, options: [.prettyPrinted, .sortedKeys]
        )
        // A named file, because the share sheet passes the filename on: what
        // lands in Files or in an email is "crease-data-2026-08-15.json"
        // rather than an untitled blob of text.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("crease-data-\(Self.fileStamp.string(from: Date())).json")
        // completeFileProtection: this is the single most concentrated PII blob
        // the app produces (profile, home address with access notes, full order
        // and courier history), so it stays encrypted at rest and unreadable
        // while the device is locked. The caller deletes it once the share sheet
        // is done rather than leaving it for iOS to purge on its own schedule.
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    private static let exportSelect = """
    *, order_items(*),
    cleaner:cleaners(id, name, phone, line1, city, state, postal_code),
    address:addresses(*),
    payments(id, kind, status, authorized_cents, captured_cents, refunded_cents, created_at),
    delivery_legs(id, leg, attempt, status, provider, tracking_url, fee_cents,
                  courier_name, courier_vehicle, dropoff_pincode,
                  dispatched_at, picked_up_at, completed_at, created_at)
    """

    private static let fileStamp: DateFormatter = {
        let f = DateFormatter()
        // Fixed locale: a filename is not a place for the reader's calendar.
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The response body as parsed JSON, not as a model. An export should
    /// carry what the database holds, not the subset the screens decode.
    private func rawRows(_ builder: PostgrestBuilder) async throws -> Any {
        let data = try await builder.execute().data
        return (try? JSONSerialization.jsonObject(with: data)) ?? []
    }

    /// Push updates for this customer's orders.
    ///
    /// A tracking screen that only refreshes on pull is a tracking screen
    /// people refresh compulsively. RLS filters what arrives, and the refetch
    /// keeps only this customer's own.
    func startWatching() async {
        guard !isGuest, channel == nil else { return }
        let ch = client.realtimeV2.channel("customer-orders")
        let changes = ch.postgresChange(AnyAction.self, schema: "public", table: "orders")
        let legChanges = ch.postgresChange(AnyAction.self, schema: "public", table: "delivery_legs")
        // What the deprecated subscribe() did: a failed join is not fatal, the
        // list still loads and refreshes on pull.
        try? await ch.subscribeWithError()
        channel = ch

        // One task over both streams, so the pair can be cancelled together
        // and neither can outlive the channel it reads from.
        watcher = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                group.addTask { for await change in changes { await self?.noted(change, idKey: "id") } }
                group.addTask { for await change in legChanges { await self?.noted(change, idKey: "order_id") } }
            }
        }
    }

    /// Which order an event is about. A delete of an order is applied at once;
    /// anything that cannot be pinned to one order falls back to a full reload.
    private func noted(_ change: AnyAction, idKey: String) {
        let record: [String: AnyJSON]
        switch change {
        case .insert(let action): record = action.record
        case .update(let action): record = action.record
        case .delete(let action):
            if idKey == "id", let id = action.oldRecord["id"]?.stringValue.flatMap(UUID.init(uuidString:)) {
                orders.removeAll { $0.id == id }
                saveCache()
                return
            }
            record = action.oldRecord
        }
        if let id = record[idKey]?.stringValue.flatMap(UUID.init(uuidString:)) {
            changedOrderIds.insert(id)
        } else {
            needsFullReload = true
        }
        reloadSoon()
    }

    /// Refetch just the orders that changed and merge them into the list,
    /// rather than the whole history for every courier ping.
    private func refresh(_ ids: Set<UUID>) async {
        guard let userId else { return }
        Perf.event("Realtime refresh")
        do {
            let fresh: [Order] = try await myOrders(Self.orderSelect, userId)
                .in("id", values: ids.map(\.uuidString))
                .execute()
                .value
            var merged = orders.filter { !ids.contains($0.id) }
            merged.append(contentsOf: fresh)
            orders = merged.sorted { $0.createdAt > $1.createdAt }
            saveCache()
        } catch {
            await loadOrders()
        }
    }

    /// Collapse a burst of row changes into one refetch.
    ///
    /// A single pickup writes the order row and its leg over and over as the
    /// courier moves — a dozen events inside two seconds, each of which used
    /// to run the whole history query from its own task, racing itself for the
    /// list it assigns. The window is short enough that the screen still moves
    /// with the driver, and events arriving inside it are absorbed rather than
    /// queued: the reload that is already coming will see them.
    private func reloadSoon() {
        guard pendingReload == nil else { return }
        pendingReload = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            // Cleared first, so a change landing during the fetch schedules
            // the next one instead of being dropped.
            pendingReload = nil
            let ids = changedOrderIds
            let full = needsFullReload || ids.isEmpty
            changedOrderIds = []
            needsFullReload = false
            if full { await loadOrders() } else { await refresh(ids) }
        }
    }

    func stopWatching() async {
        watcher?.cancel()
        watcher = nil
        pendingReload?.cancel()
        pendingReload = nil
        if let channel { await client.realtimeV2.removeChannel(channel) }
        channel = nil
    }
}
