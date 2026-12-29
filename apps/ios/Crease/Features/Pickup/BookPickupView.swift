import MapKit
import SwiftUI

/// The booking screen: route on a map, options in a sheet over it.
///
/// Modelled on the ride-hailing pattern people already know — see the map,
/// pick a tier, one confirm button that never moves. The important difference
/// is what the price means: this is the courier fee only. The cleaning bill is
/// settled with the shop, and the copy says so plainly rather than letting
/// someone discover it later.
struct BookPickupView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var store: OrderStore
    @Environment(\.dismiss) private var dismiss

    /// The door, and the note that tells a courier which one.
    ///
    /// State rather than constants: checkout can move the pin and rewrite the
    /// instructions, and both have to survive back into this screen — a booking
    /// corrected at the last step must not be dispatched to the address it was
    /// corrected away from.
    @State private var pickup: ResolvedAddress
    @State private var dropoffNotes: String

    /// When booking "your usual": its shop and lines open prefilled.
    private let usual: UsualOrder?
    /// The service the customer tapped on Home or Services, if any. Kept even
    /// when the chosen shop has no price for it: the booking says so rather
    /// than quietly turning a dry-cleaning order into wash & fold (owner,
    /// 2026-10-08).
    private let requestedKind: ServiceKind?
    @State private var kindUnavailable = false
    @State private var appliedUsual = false

    /// One step back: the address screen when the booking came from it
    /// (owner, 2026-11-22: "I should be able to swipe back to previous
    /// screen"). Nil means there is no earlier step, and Back leaves.
    private let onBack: (() -> Void)?

    init(pickup: ResolvedAddress, accessNotes: String, usual: UsualOrder? = nil, intent: BookingIntent = BookingIntent(), onBack: (() -> Void)? = nil) {
        self.onBack = onBack
        _pickup = State(initialValue: pickup)
        _dropoffNotes = State(initialValue: accessNotes)
        self.usual = usual
        // A tile or "Later" on Home already answered one of this screen's
        // questions; open with that answer chosen rather than asking again.
        if let tier = ServiceOption.all.first(where: { $0.id == intent.tierId }) {
            _selected = State(initialValue: tier)
        }
        if let kind = intent.kind { _serviceKind = State(initialValue: kind) }
        requestedKind = intent.kind
        if let when = intent.when, when.timeIntervalSinceNow >= 3600 {
            _scheduledPickup = State(initialValue: when)
        }
    }

    @State private var camera: MapCameraPosition = .automatic
    /// The driving route to the shop: a solid accent line, with the Comet
    /// streak running along it (RouteComet) once the camera has framed it.
    @State private var route: [CLLocationCoordinate2D] = []
    /// The route, and the door, in the map view's own points, kept current as
    /// the map moves, for what is drawn over it.
    @State private var routeOnScreen: [CGPoint] = []
    @State private var pickupOnScreen: CGPoint?
    @State private var cometStart = Date.distantFuture
    /// The strip of map the customer can actually see: below the address bar
    /// and above the options sheet, which covers more than half the screen.
    /// The trip is framed into that strip, not into the middle of the whole
    /// map, where the sheet would hide the shop.
    ///
    /// MapKit fits a camera rect to the whole map view, which runs full-bleed
    /// under the status bar and the sheet, so that is measured too.
    @State private var mapFrame: CGRect = .zero
    @State private var openFrame: CGRect = .zero
    @State private var headerBottom: CGFloat = 0
    /// The options sheet rises in once, after the map has started moving.
    @State private var sheetShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: ServiceOption = .recommended
    @State private var cleaner: Cleaner?
    @State private var submitting = false
    @State private var error: String?
    /// When the courier should come, or nil for "as soon as one can get here".
    ///
    /// Every booking used to be the latter with no way to say otherwise: the
    /// order was stamped now → now+2h whatever the customer wanted, so a bag
    /// booked at midnight asked for a driver at midnight.
    @State private var scheduledPickup: Date?
    @State private var choosingCleaner = false
    /// Changing the door from the trip bar: the address search, then the pin.
    @State private var editingPickup: PickupEdit?
    enum PickupEdit: Identifiable {
        case search
        case pin(ResolvedAddress)
        var id: String {
            switch self {
            case .search: "search"
            case .pin: "pin"
            }
        }
    }
    /// Set when the server priced this route above the published fee. Nothing
    /// has been charged at that point — it is a question, and the answer either
    /// pays the real price or leaves the draft alone.
    @State private var repricedTo: (orderId: UUID, serviceTier: String, cents: Int)?
    /// Which service this order is: dry cleaning, laundry by the pound, or a
    /// press. It travels on the order row, so the counter knows what was asked
    /// for before the bag is opened, and the database refuses any line that
    /// does not match it.
    @State private var serviceKind: ServiceKind = .dryClean
    /// The chosen shop's own price list, refetched whenever the shop changes.
    @State private var menu: [ServiceItem] = []
    /// What the customer says is in the bag, keyed by service item. Garments
    /// for per-piece services, pounds for per-pound ones.
    @State private var quantities: [UUID: Double] = [:]
    @State private var choosingItems = false
    /// The checkout screen. Booking is two steps now: choose, then see the
    /// whole bill before any money moves.
    @State private var reviewing = false
    @StateObject private var checkout = Checkout()
    @StateObject private var extras = OrderExtras()
    @StateObject private var translator = NoteTranslator()
    @State private var draft: Draft?
    /// Whether this screen is still the one presented.
    ///
    /// The payment sheet goes up from whatever UIKit controller is topmost,
    /// which after a dismissal is the order list — so a booking that outlives
    /// its screen puts a sheet over Orders with nothing to explain it, and
    /// paying that sheet dispatches a courier for a booking the customer
    /// walked away from. Read from the environment rather than tracked with
    /// `onDisappear`: swapping the cover's item from the address step to this
    /// one delivers a disappear into the same slot after this view has already
    /// appeared, and a flag cleared by that event kills the live booking it
    /// was meant to protect.
    @Environment(\.isPresented) private var isPresented

    /// How many pieces the customer says are in the bag, 0 when the order is
    /// weighed rather than counted.
    ///
    /// Derived from the garments they picked instead of typed into a second
    /// control. It used to be its own stepper, which asked the same question
    /// twice and let the two answers disagree — and this number is what the
    /// shop checks the bag against, the earliest moment a garment lost in
    /// transit can be noticed.
    private var declaredPieceCount: Int {
        declaredLines
            .filter { !$0.item.isByWeight }
            .reduce(0) { $0 + Int($1.entered) }
    }

    /// The lines the customer has actually put something into.
    private var declaredLines: [(item: ServiceItem, entered: Double)] {
        // A return carries no cleaning: the clothes are at the shop already and
        // already paid for. Anything counted under another tier stays in the
        // dictionary and comes back if they switch tiers again.
        guard selected.carriesCleaning else { return [] }
        return menu
            .filter { $0.serviceType == serviceKind.rawValue }
            .compactMap { item in
                let entered = quantities[item.id] ?? 0
                return entered > 0 ? (item, entered) : nil
            }
    }

    /// Whether the chosen shop has published prices for the chosen service.
    /// True while the price list is still loading, so the screen does not
    /// flash "not offered" before it knows.
    private var kindOffered: Bool {
        menu.isEmpty || menu.contains { $0.serviceType == serviceKind.rawValue }
    }

    /// The services this shop does sell, for the "not offered" choices.
    private var offeredKinds: [ServiceKind] {
        ServiceKind.allCases.filter { k in menu.contains { $0.serviceType == k.rawValue } }
    }

    /// What the cleaning is expected to cost at this shop's prices. Zero until
    /// something is picked — and zero is honest there, not a quote of free.
    private var estimateCents: Int { ServicePricing.subtotalCents(declaredLines) }

    /// One charge covers both halves: Crease is merchant of record and pays
    /// the shop afterwards, on whichever rail they chose. So this is the
    /// number on the button, not the courier fee it used to show.
    private var totalCents: Int { estimateCents + selected.priceCents }

    /// The order this screen already created, and the choice it was created
    /// for. Kept so a retry can pay for it instead of making another, and
    /// discarded as soon as the choice changes — the price and the shop are
    /// baked into the row at insert.
    private struct Draft {
        let id: UUID
        let tier: String
        let cleanerId: UUID
    }

    var body: some View {
        ZStack(alignment: .top) {
            map
            VStack(spacing: 10) {
                header
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { headerBottom = $0 }
            .animation(.easeInOut(duration: 0.25), value: submitting)
        }
        // This ZStack stops where the options sheet starts, so its frame is
        // the part of the map left open.
        .onGeometryChange(for: CGRect.self) { Self.vertical($0.frame(in: .global)) } action: { openFrame = $0 }
        .onChange(of: openFrame) { _, _ in frameRoute(animated: false) }
        .safeAreaInset(edge: .bottom) {
            optionsSheet
                .offset(y: sheetShown || reduceMotion ? 0 : 520)
                .onAppear { withAnimation(Motion.settle.delay(0.15)) { sheetShown = true } }
        }
        .edgeSwipeBack(enabled: !submitting) { goBack() }
        .task(id: RouteKey(pickup: PinPoint(pickup.meetingPoint), shop: cleaner?.id)) { await drawRoute() }
        .task(id: PinPoint(pickup.coordinate)) { await store.loadPickupWait(at: pickup.coordinate) }
        .fullScreenCover(item: $editingPickup) { step in
            switch step {
            case .search:
                AddressEntryView(
                    onPicked: { resolved in
                        // The search closes itself; the pin follows it, as it
                        // does at the start of a booking (MainTabView).
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            editingPickup = .pin(resolved)
                        }
                    },
                    onPickedSaved: { saved in
                        guard saved.knownCoordinate == nil else {
                            movePickup(to: saved.asResolved, notes: saved.accessNotes ?? "")
                            return
                        }
                        Task {
                            let located = await MainTabView.geocoded(saved)
                            try? await Task.sleep(for: .milliseconds(350))
                            editingPickup = .pin(located)
                        }
                    }
                )
                .environmentObject(store)
                .presentationBackground(.clear)
            case let .pin(resolved):
                PinConfirmView(address: resolved, shop: cleaner?.coordinate, onBack: {
                    editingPickup = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        editingPickup = .search
                    }
                }) { confirmed, notes in
                    PinMemory.remember(resolved, at: confirmed.coordinate)
                    PinMemory.remember(confirmed, at: confirmed.coordinate)
                    movePickup(to: confirmed, notes: notes)
                    editingPickup = nil
                }
                // See-through while an edge swipe slides it away, so the
                // screen underneath shows rather than a black gap.
                .presentationBackground(.clear)
            }
        }
        .sheet(isPresented: $choosingCleaner) {
            CleanerPickerView(
                cleaners: store.cleaners,
                pickup: pickup.coordinate,
                selected: cleaner
            ) { picked in
                withAnimation(.easeInOut(duration: 0.4)) { cleaner = picked }
                frameRoute()
            }
            .presentationDetents([.medium, .large])
        }
        // Full screen, not a sheet: Stripe's own sheet presents over whatever is
        // topmost and grows to fit the wallets it offers, so the bill has to
        // own a screen whose top it cannot reach.
        .fullScreenCover(isPresented: $reviewing) {
            CheckoutView(
                pickup: $pickup,
                dropoffNotes: $dropoffNotes,
                cleaner: $cleaner,
                selected: $selected,
                serviceKind: $serviceKind,
                quantities: $quantities,
                scheduledPickup: $scheduledPickup,
                extras: extras,
                translator: translator,
                addressLabel: addressLabel,
                menu: menu,
                lines: declaredLines,
                cleaningCents: estimateCents,
                // Both are always zero today. Rendered from the order's own
                // fields rather than hidden, so the day either becomes real the
                // checkout does not have to be rewritten to say so.
                serviceFeeCents: 0,
                taxCents: 0,
                holdCents: ServicePricing.holdCents(
                    cleaningCents: estimateCents,
                    fixedCents: selected.priceCents
                ),
                errorMessage: error,
                working: submitting
            ) {
                Task { await book() }
            }
            .environmentObject(store)
            // The booking shows through while checkout is swiped away.
            .presentationBackground(.clear)
        }
        .confirmationDialog(
            "\(cleaner?.name ?? "This shop") doesn't offer \(serviceKind.label.lowercased()) yet",
            isPresented: $kindUnavailable,
            titleVisibility: .visible
        ) {
            ForEach(offeredKinds) { kind in
                Button("Switch to \(kind.label)") {
                    withAnimation(Motion.snappy) { serviceKind = kind }
                    // Opens at the shop's floor, as a fresh booking would.
                    if let line = ServicePricing.lineToOpenAtMinimum(menu: menu, serviceType: kind.rawValue, entered: quantities) {
                        quantities[line.id] = ServicePricing.openingUnits(line)
                    }
                }
            }
            if store.cleaners.count > 1 {
                Button("Choose another cleaner") { choosingCleaner = true }
            }
            Button("Keep \(serviceKind.label)", role: .cancel) {}
        } message: {
            Text("Prices come from the shop, and they haven't published \(serviceKind.label.lowercased()) prices.")
        }
        .sheet(isPresented: $choosingItems) {
            ServiceMenuView(
                shopName: cleaner?.name ?? "This shop",
                menu: menu,
                kind: $serviceKind,
                quantities: $quantities,
                extras: extras
            )
            .presentationDetents([.large])
        }
        // A route outside the flat-rate courier band costs more to drive than
        // the published fee collects. The customer gets the real number and a
        // choice, rather than a card charge that does not match the button they
        // tapped. Declining leaves the draft to be paid — or abandoned — later.
        .alert(
            "This trip costs more",
            isPresented: Binding(
                get: { repricedTo != nil },
                set: { if !$0 { repricedTo = nil } }
            ),
            presenting: repricedTo
        ) { priced in
            Button("Pay \(priced.cents.asMoney)") {
                repricedTo = nil
                Task {
                    await settle(
                        orderId: priced.orderId,
                        serviceTier: priced.serviceTier,
                        agreedCents: priced.cents
                    )
                }
            }
            Button("Cancel", role: .cancel) { repricedTo = nil }
        } message: { priced in
            Text(
                "\(cleaner?.name ?? "This shop") is farther than our standard rate covers, so this trip is \(priced.cents.asMoney) instead of \(selected.priceCents.asMoney). Nothing has been charged."
            )
        }
        // Checkout can move the pin, and the map underneath is stale the moment
        // it does — a route drawn to the door the customer just corrected away
        // from.
        .onChange(of: pickup) { _, _ in frameRoute() }
        // A time named in "Describe your order". Under an hour out is what
        // Standard already does, so it stays Standard rather than becoming a
        // slot the scheduler would refuse.
        .onChange(of: extras.requestedPickup) { _, when in
            guard let when else { return }
            scheduledPickup = when.timeIntervalSinceNow >= 3600 ? when : nil
        }
        .task {
            if store.cleaners.isEmpty { await store.loadCleaners() }
            // Nearest, not first alphabetically — but the customer can change
            // it, which is the point.
            cleaner = store.cleaners.first { $0.id == usual?.cleanerId } ?? store.cleaners.min {
                ($0.milesFrom(pickup.coordinate) ?? .greatestFiniteMagnitude)
                    < ($1.milesFrom(pickup.coordinate) ?? .greatestFiniteMagnitude)
            }
            frameRoute()
        }
        // Prices belong to the shop, so the list is refetched when the shop
        // changes and the counts are dropped with it: three shirts at one
        // shop's $3.49 are not three shirts at another's, and carrying the
        // numbers across would quote the new shop's name over the old shop's
        // price.
        .task(id: cleaner?.id) {
            guard let id = cleaner?.id else { menu = []; return }
            quantities.removeAll()
            menu = await store.serviceMenu(for: id)
            // Falls back to what the shop sells only when nobody asked for a
            // service. A service the customer picked stays picked, and the
            // screen says the shop does not offer it (see kindOffered).
            if requestedKind == nil,
               !menu.contains(where: { $0.serviceType == serviceKind.rawValue }),
               let first = ServiceKind.allCases.first(where: { k in menu.contains { $0.serviceType == k.rawValue } }) {
                serviceKind = first
            }
            // Laundry opens at the shop's own weight floor rather than at
            // nothing: under the minimum every weight bills the minimum, so a
            // line sitting at zero quotes $0.00 for a bag that cannot cost less
            // than the floor, and asks the customer to discover the floor in
            // the small print and dial it in by hand on every order. Set here,
            // where the price list arrives, because this is the one spot
            // outside a view update that knows both the menu and the bag.
            if let usual, !appliedUsual, id == usual.cleanerId {
                appliedUsual = true
                let lines = usual.quantities(on: menu)
                if let first = lines.keys.first.flatMap({ key in menu.first { $0.id == key } }),
                   let kind = ServiceKind(rawValue: first.serviceType) {
                    serviceKind = kind
                }
                if !lines.isEmpty {
                    quantities = lines
                    return
                }
            }
            if let line = ServicePricing.lineToOpenAtMinimum(
                menu: menu,
                serviceType: serviceKind.rawValue,
                entered: quantities
            ) {
                quantities[line.id] = ServicePricing.openingUnits(line)
            }
        }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                // The door's caption is drawn over the map (mapOverlay), so the
                // streak passes under it rather than across it.
                Annotation("Pickup", coordinate: pickup.meetingPoint, anchor: .center) {
                    RouteEndpoint(square: false)
                }
                if let c = cleanerCoordinate {
                    Annotation(cleaner?.name ?? "Cleaner", coordinate: c, anchor: .center) {
                        RouteEndpoint(square: true)
                    }
                    if route.count > 1 {
                        MapPolyline(coordinates: route)
                            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .onMapCameraChange(frequency: .continuous) { _ in locateOnScreen(proxy) }
            // A new route (set with its start time) before the camera moves.
            .onChange(of: cometStart) { _, _ in locateOnScreen(proxy) }
            .overlay { mapOverlay }
            .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
            // A reader that itself ignores the safe area reports the full-bleed
            // frame; onGeometryChange on the map reports only its safe part.
            .background {
                GeometryReader { g in
                    Color.clear
                        .onAppear { mapFrame = Self.vertical(g.frame(in: .global)) }
                        .onChange(of: g.size) { _, _ in mapFrame = Self.vertical(g.frame(in: .global)) }
                }
                .ignoresSafeArea()
            }
            .ignoresSafeArea()
        }
    }

    private func locateOnScreen(_ proxy: MapProxy) {
        routeOnScreen = route.compactMap { proxy.convert($0, to: .local) }
        pickupOnScreen = proxy.convert(pickup.meetingPoint, to: .local)
    }

    /// Over the map: the Comet streak and its car (the car parked partway along
    /// under Reduce Motion, with no streak), the two ends
    /// again so the streak never covers them, and the door's caption on top.
    /// "Driver", not a bare duration: the only time this screen can honestly
    /// quote is the courier's arrival, never the whole cycle
    /// (testBookingQuotesOnlyTheDriverEta).
    @ViewBuilder private var mapOverlay: some View {
        ZStack {
            if !reduceMotion, cleanerCoordinate != nil, routeOnScreen.count > 1 {
                RouteComet(points: routeOnScreen, start: cometStart)
                RouteEndpoint.dot(square: false).position(routeOnScreen[0])
                RouteEndpoint.dot(square: true).position(routeOnScreen[routeOnScreen.count - 1])
            } else if reduceMotion, cleanerCoordinate != nil,
                      let place = RouteCar.place(along: routeOnScreen, at: 0.4) {
                // Under Reduce Motion the car stands still, partway along the route.
                RouteCar()
                    .rotationEffect(place.heading + .degrees(90))
                    .position(place.point)
            }
            if let at = pickupOnScreen, let minutes = waitMinutes(selected) {
                RouteEndpoint.caption("Driver \(minutes) min")
                    // Its bottom edge 4 pt above the 34 pt marker around the door.
                    .frame(width: 240, height: 60, alignment: .bottom)
                    .position(x: at.x, y: at.y - 17 - 4 - 30)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
        .animation(Motion.settle, value: waitMinutes(selected))
    }

    private struct RouteKey: Equatable {
        let pickup: PinPoint
        let shop: UUID?
    }

    /// Fetches the driving route (one free MapKit request per pickup/shop
    /// pair), frames it, and sets the Comet going once the camera has
    /// settled. Falls back to a straight line when directions are
    /// unavailable, so the map never shows nothing.
    private func drawRoute() async {
        guard let shop = cleanerCoordinate else { route = []; cometStart = .distantFuture; return }
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: pickup.meetingPoint))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: shop))
        request.transportType = .automobile
        let found = try? await MKDirections(request: request).calculate().routes.first?.polyline.coordinates
        guard !Task.isCancelled else { return }
        // Corners rounded (RouteSmoothing), not the street grid's sharp elbows.
        route = found.map(RouteSmoothing.smoothed) ?? [pickup.meetingPoint, shop]
        // The road can bow well outside the two endpoints; frame what is
        // about to be drawn.
        frameRoute()
        // The camera's framing animation runs 0.9 s.
        cometStart = Date().addingTimeInterval(1.0)
    }

    private var cleanerCoordinate: CLLocationCoordinate2D? { cleaner?.coordinate }

    /// Frames the whole trip, door to shop along the driving route, into the
    /// open strip above the options sheet. Until the screen has been measured
    /// it falls back to centring the two ends.
    /// A frame with its x dropped: the back swipe slides the whole screen
    /// sideways, and the map and the open strip always share an x anyway, so
    /// a drag should not re-frame the map on every step.
    private static func vertical(_ f: CGRect) -> CGRect {
        CGRect(x: 0, y: f.minY, width: f.width, height: f.height)
    }

    private func frameRoute(animated: Bool = true) {
        guard let c = cleanerCoordinate else { return }
        let points = route + [pickup.meetingPoint, c]
        // In the map view's own coordinates.
        let visible = CGRect(
            x: 0,
            y: headerBottom - mapFrame.minY,
            width: openFrame.width,
            height: openFrame.maxY - headerBottom
        )
        let target: MapCameraPosition
        if let rect = RouteFraming.mapRect(points: points, mapSize: mapFrame.size, visible: visible) {
            target = .rect(rect)
        } else {
            let midLat = (pickup.meetingPoint.latitude + c.latitude) / 2
            let midLon = (pickup.meetingPoint.longitude + c.longitude) / 2
            target = .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: midLat, longitude: midLon),
                span: MKCoordinateSpan(latitudeDelta: abs(pickup.meetingPoint.latitude - c.latitude) * 2.6 + 0.008,
                                       longitudeDelta: abs(pickup.meetingPoint.longitude - c.longitude) * 2.6 + 0.008)
            ))
        }
        if animated {
            withAnimation(.easeInOut(duration: 0.9)) { camera = target }
        } else {
            camera = target
        }
    }

    /// A new door for this booking. Its own instructions come with it: the old
    /// address's ("buzz 4B") would send the courier to the wrong bell. The shop
    /// and the items stay; the route redraws from the new door.
    private func movePickup(to resolved: ResolvedAddress, notes: String) {
        pickup = resolved
        dropoffNotes = notes
    }

    private func goBack() {
        guard !submitting else { return }
        if let onBack { onBack() } else { dismiss() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            // Closed while a booking is in flight. The order row and the
            // payment intent are already being created by then, and leaving
            // this live means the customer can walk out mid-charge — there is
            // no cancel to offer them at that point, only a screen that has to
            // stay put until the sheet answers.
            Button { goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.app(.body).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Theme.raised, in: Circle())
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            }
            .disabled(submitting)
            .accessibilityLabel("Back")

            // Each end of the trip is its own button (owner, 2026-12-10: "If
            // someone touches the address bar on top they should be able to
            // edit the to or from location"): the door reopens the address
            // search and pin, the shop opens the cleaner list. Both change the
            // booking in place, so the items already chosen stay chosen.
            HStack(spacing: 6) {
                Button { editingPickup = .search } label: {
                    Text(pickup.line1).lineLimit(1)
                        .frame(minHeight: 44)
                        .padding(.leading, 16)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("From \(pickup.line1)")
                .accessibilityHint("Changes the pickup address")
                .accessibilityIdentifier("trip-from")
                Image(systemName: "arrow.right").font(.app(.caption2))
                    .accessibilityHidden(true)
                Button { choosingCleaner = true } label: {
                    Text(cleaner?.name ?? "Nearest cleaner").lineLimit(1)
                        .frame(minHeight: 44)
                        .padding(.trailing, 16)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("To \(cleaner?.name ?? "the nearest cleaner")")
                .accessibilityHint("Changes the cleaner")
                .accessibilityIdentifier("trip-to")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.ink)
            .disabled(submitting)
            .font(.app(.subheadline).weight(.semibold))
            .background(Theme.raised, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    private var optionsSheet: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Theme.line)
                .frame(width: 40, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 14)

            if let error {
                Text(error)
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.danger)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            if submitting {
                // The review above is now saying all of this, and the live
                // controls under a payment sheet are worse than redundant: a
                // "Change" chevron next to a card being charged offers
                // something the screen cannot honour.
                payingPlaceholder
            } else {
                bookingControls
            }
        }
        .background(Theme.canvas)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 16, y: -4)
        .ignoresSafeArea(edges: .bottom)
    }

    private var payingPlaceholder: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("Completing your booking…")
                .font(.app(.subheadline))
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 28)
    }

    @ViewBuilder private var bookingControls: some View {
        Group {
            NumberedStepper(current: 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

            cleanerRow
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

            // The three tiers as plain chips, name and price only (owner,
            // 2026-11-22: "should be simpler"). The chosen one's driver time
            // and what it covers are the line under them. No per-chip
            // entrance animation: it ran on its own clock while the sheet
            // slid up, so the chips drew over the step header for a moment.
            HStack(spacing: 8) {
                ForEach(ServiceOption.all) { option in
                    optionRow(option)
                }
            }
            .padding(.horizontal, 20)

            if selected.carriesCleaning {
                serviceRow
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            }

            Text(feeExplainer)
                .font(.app(.caption))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 12)

            let blocked = selected.carriesCleaning && !kindOffered
            let empty = selected.carriesCleaning && declaredLines.isEmpty
            TotalBar(
                amount: blocked || empty ? nil : totalCents.asMoney,
                note: "Total · est. · held, not charged",
                action: blocked ? "\(serviceKind.label) isn't offered here"
                    : empty ? "Choose what you're sending" : "Continue",
                enabled: !(cleaner == nil || (selected.carriesCleaning && menu.isEmpty))
            ) {
                if blocked {
                    kindUnavailable = true
                } else if empty {
                    choosingItems = true
                } else {
                    reviewing = true
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
    }

    /// The driver time a tier shows: the typical wait near this door once
    /// enough real pickups say so, else the tier's estimate. Same number as
    /// checkout's "Now" card.
    private func waitMinutes(_ option: ServiceOption) -> Int? {
        store.pickupWaitMinutes(near: pickup.coordinate, tierEstimate: option.pickupEtaMinutes)
    }

    private var feeExplainer: String {
        let shop = cleaner?.name ?? "the shop"
        // The chips no longer carry the driver time, so the chosen tier's
        // leads the sentence that explains it.
        let eta = waitMinutes(selected).map { "Driver in about \($0) min. " } ?? ""
        return eta + feeCovers(shop)
    }

    private func feeCovers(_ shop: String) -> String {
        switch selected.id {
        case "pickup_only":
            return "One payment covers the courier to \(shop) and their cleaning. You collect it from their counter when it's done."
        case "return_only":
            return "You drop the bag at \(shop). One payment covers their cleaning and the courier back — pick a delivery time once it's ready."
        default:
            return "One payment covers pickup, delivery and \(shop)'s cleaning. They'll tell you when it's ready and you choose a delivery time."
        }
    }

    /// What service, and what is in the bag — the question the app never asked.
    ///
    /// Before this the booking screen collected a bare piece count and sent
    /// `estimate_subtotal_cents = 0`, so the hold was the courier fee plus $15
    /// of headroom and every real cleaning bill blew straight through it into
    /// the approval flow. The customer found out what their clothes cost after
    /// they had already left the house.
    private var serviceRow: some View {
        Button { choosingItems = true } label: {
            HStack(spacing: 14) {
                IllustrationTile(art: serviceKind.illustration, size: 60, corner: 18, inset: 0.1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(serviceKind.label)
                        .font(.app(.headline))
                    Text(declaredSummary)
                        .font(.app(.caption))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if estimateCents > 0 {
                    Text(estimateCents.asMoney)
                        .font(.app(.subheadline).weight(.semibold).monospacedDigit())
                }
                Image(systemName: "chevron.right")
                    .font(.app(.footnote).weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            .outlineCard(padding: 10)
        }
        .buttonStyle(PressableStyle())
        .disabled(menu.isEmpty)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(serviceKind.label). \(declaredSummary). \(estimateCents > 0 ? "Estimated \(estimateCents.asMoney)." : "")")
        .accessibilityHint("Choose the service and what is in the bag")
    }

    private var declaredSummary: String {
        guard kindOffered else {
            return "\(cleaner?.name ?? "This shop") doesn't offer \(serviceKind.label.lowercased()) yet"
        }
        guard !declaredLines.isEmpty else {
            return menu.isEmpty ? "Loading this shop's prices…" : "Tap to choose what you're sending"
        }
        return declaredLines
            .map { line in
                line.item.isByWeight
                    ? "\(formatted(line.entered)) lb \(line.item.label.lowercased())"
                    : "\(Int(line.entered)) × \(line.item.label.lowercased())"
            }
            .joined(separator: ", ")
    }

    private func formatted(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// What the saved address is called, when this pickup point is one of
    /// them. "Home" is the label the first saved address gets, so most of the
    /// time this is the word the customer chose for their own door.
    private var addressLabel: String {
        store.addresses.first { $0.isSamePlace(as: pickup) }?.label ?? "Pickup address"
    }

    private var cleanerRow: some View {
        Button { choosingCleaner = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "storefront.fill")
                    .font(.app(size: 20).weight(.semibold))
                    .foregroundStyle(Theme.glyph)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cleaner?.name ?? "Choose a cleaner")
                        .font(.app(.body).weight(.semibold))
                    if let cleaner, let miles = cleaner.milesFrom(pickup.coordinate) {
                        Text(String(format: "%.1f mi away · %dh turnaround", miles, cleaner.turnaroundHours))
                            .font(.app(.subheadline)).foregroundStyle(Theme.muted)
                    } else {
                        Text("Tap to pick a partner shop")
                            .font(.app(.subheadline)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer()
                Text("Change")
                    .font(.app(.footnote).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.surface, in: Capsule())
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cleaner: \(cleaner?.name ?? "none chosen"). Tap to change.")
    }

    private func optionRow(_ option: ServiceOption) -> some View {
        let isSelected = option.id == selected.id
        return Button {
            withAnimation(Motion.snappy) { selected = option }
        } label: {
            VStack(spacing: 2) {
                Text(option.name)
                    .font(.app(.subheadline).weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(option.priceCents.asMoney)
                    .font(.app(.caption).monospacedDigit())
                    .opacity(0.75)
            }
            .foregroundStyle(isSelected ? Theme.onInk : Theme.ink)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? Theme.ink : Theme.surface)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(option.name), \(option.priceCents.asMoney)\(option.isRecommended ? ", Best value" : ""). \(waitMinutes(option).map { "Driver in about \($0) minutes. " } ?? "")\(option.blurb)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
    }

    private func book() async {
        guard let cleaner, let userId = session.userId else { return }
        submitting = true
        error = nil
        defer { submitting = false }

        // A dismissed payment sheet leaves the draft row behind. Retrying the
        // same choice pays for that row rather than inserting another order —
        // otherwise every abandoned tap adds a near-identical draft to the
        // list and none of them can be told apart.
        if let draft, draft.tier == selected.id, draft.cleanerId == cleaner.id {
            // The count is the one field the customer can revise between
            // attempts, so the retry carries whatever the stepper says now —
            // including nothing.
            await store.setCustomerItemCount(orderId: draft.id, count: declaredPieceCount > 0 ? declaredPieceCount : nil)
            await store.replaceDeclaredItems(orderId: draft.id, lines: declaredLines)
            await settle(orderId: draft.id, serviceTier: draft.tier, agreedCents: selected.priceCents)
            return
        }

        // The choice changed, so the draft on this screen is superseded — and
        // it may already own a live PaymentIntent from an abandoned sheet.
        // Cancel it before booking the replacement: the row cannot be reused
        // at a new price (the intent is minted once per order and Stripe
        // returns the original amount on a retry), so left alone it is an
        // uncollected hold on the customer's card next to an order they are
        // no longer buying.
        if let superseded = draft {
            await store.discardDraft(orderId: superseded.id)
            draft = nil
        }

        // Reuse a saved address when it is the same place. Inserting on every
        // booking piled up near-identical rows and made the saved list useless
        // after a handful of orders.
        let existing = store.addresses.first { $0.isSamePlace(as: pickup) }
        let saved: Address
        if let existing {
            // Same place, possibly a different door. Checkout can move the pin
            // and rewrite the instructions, and reusing the row without folding
            // those in sends the courier to the point the customer just
            // corrected away from.
            let notes = dropoffNotes.isEmpty ? nil : dropoffNotes
            if notes != existing.accessNotes
                || existing.lat != pickup.coordinate.latitude
                || existing.lng != pickup.coordinate.longitude {
                await store.updateAddressDetails(
                    id: existing.id,
                    accessNotes: notes,
                    lat: pickup.coordinate.latitude,
                    lng: pickup.coordinate.longitude
                )
            }
            saved = existing
        } else {
            // First address someone saves is almost always where they live, so
            // label it Home rather than "Pickup" — that label is what the
            // pinned row on the search screen shows.
            let label = store.addresses.isEmpty ? "Home" : nil
            guard let created = await store.addAddress(.init(
                user_id: userId,
                label: label,
                line1: pickup.line1,
                city: pickup.city,
                state: pickup.state,
                postal_code: pickup.postalCode,
                access_notes: dropoffNotes.isEmpty ? nil : dropoffNotes,
                lat: pickup.coordinate.latitude,
                lng: pickup.coordinate.longitude
            )) else {
                error = store.errorMessage ?? "Couldn't save that address."
                return
            }
            saved = created
        }

        // The slot they picked, or the next driver. Twenty minutes wide either
        // way: it is the width the checkout quotes, and an order whose window
        // disagrees with the screen that sold it is an order the dispatcher
        // prices against a promise nobody made.
        let windowStart = scheduledPickup ?? Date()
        let windowEnd = windowStart.addingTimeInterval(20 * 60)
        // Priced at the tier the customer actually chose. Previously this was
        // always zero, so every booking was free — the screen promised a price
        // the order did not carry.
        // What the shop reads at the counter: stain notes, care-label
        // findings, the claim ticket and the handoff photo count — in the
        // shop's own language too when it reads another one (original kept).
        var shopNote = extras.shopNote(returnOnly: !selected.carriesCleaning)
        if let note = shopNote, let language = NoteTranslator.targetLanguage(shop: cleaner.notesLanguage) {
            shopNote = ShopNote.withTranslation(note, translated: await translator.translate(note, into: language))
        }

        guard let created = await store.createOrder(.init(
            customer_id: userId,
            cleaner_id: cleaner.id,
            address_id: saved.id,
            status: "draft",
            // What the customer picked off this shop's price list. It sizes
            // the hold, so a bag declared honestly is captured without ever
            // troubling them for an approval — which is what the approval flow
            // was for, rather than the every-order tollgate a zero made it.
            estimate_subtotal_cents: estimateCents,
            delivery_fee_cents: selected.priceCents,
            service_tier: selected.id,
            service_type: serviceKind.rawValue,
            pickup_window_start: windowStart,
            pickup_window_end: windowEnd,
            customer_notes: shopNote,
            customer_item_count: declaredPieceCount > 0 ? declaredPieceCount : nil,
            weight_estimate_lb: selected.carriesCleaning && serviceKind == .washFold ? extras.weightEstimate?.pounds : nil,
            weight_estimate_method: selected.carriesCleaning && serviceKind == .washFold ? extras.weightEstimate?.method : nil
        )) else {
            error = store.errorMessage ?? "Couldn't book that pickup."
            return
        }

        // The itemised list, so the counter starts from what the customer said
        // rather than a blank form. Best effort: the estimate is already on the
        // order and the shop counts the bag regardless, so a failure here costs
        // a head start, not the booking.
        await store.replaceDeclaredItems(orderId: created.id, lines: declaredLines)
        // The custody record and stain close-ups, before any courier is booked.
        if !extras.photos.isEmpty {
            await store.uploadOrderPhotos(orderId: created.id, photos: extras.photos)
        }
        LastBagSize.remember(quantities, menu: menu)

        // The order exists as a draft and becomes scheduled only once it is
        // paid for. An unpaid draft dispatches nobody.
        draft = Draft(id: created.id, tier: selected.id, cleanerId: cleaner.id)
        await settle(orderId: created.id, serviceTier: selected.id, agreedCents: selected.priceCents)
    }

    /// Charge the courier fee and let the dispatcher decide what the order
    /// becomes.
    ///
    /// The server is what calls an order paid. This used to flip the row to
    /// `scheduled` from the phone the moment Stripe's sheet closed, which is
    /// how you get an order that looks scheduled to its owner and unpaid to
    /// everyone else — including the code that refuses to dispatch a courier
    /// for it.
    /// The tier travels with the order id rather than being read off
    /// `selected`, because it is what the dispatcher's answer has to be judged
    /// against: a booking with no courier is normal for return-only and a
    /// silent failure for everything else, and the row being settled is not
    /// always the choice currently highlighted on screen.
    private func settle(orderId: UUID, serviceTier: String, agreedCents: Int) async {
        guard let token = try? await store.accessToken() else {
            error = "Please sign in again."
            return
        }
        // The draft survives this screen; a payment sheet does not. Leave the
        // order to be paid from its own detail screen rather than putting a
        // sheet up over whatever the customer moved on to.
        guard isPresented else { return }

        let confirmation = await checkout.pay(
            orderId: orderId,
            accessToken: token,
            pickupSpot: .some(pickup.spot),
            agreedCents: agreedCents,
            // The checkout screen is the one they tapped Pay on, so its being
            // up is the honest answer to "are they still here".
            stillOnScreen: { reviewing && isPresented }
        )
        switch checkout.state {
        case .paid:
            // The dispatcher promoted the order and booked the courier before
            // it answered, so the list this returns to is already right.
            await store.loadOrders()
            // Unless it could not find one. The money moved either way, so
            // leaving on the success animation would hide a paid order that
            // nobody is coming for behind a list of finished ones.
            if let problem = confirmation?.problem(serviceTier: serviceTier) {
                error = problem
            } else {
                // The only honest moment to ask. A driver is now coming, the
                // next thing that happens is hours away, and it happens with
                // the app closed — so the prompt needs no explaining. Awaited
                // before the dismiss, because a system alert raised into a
                // screen that is already going away can be dropped, and iOS
                // never offers that alert a second time.
                await PushRegistrar.shared.askAfterBooking()
                reviewing = false
                dismiss()
            }
        case let .failed(message):
            // A declined card used to close the sheet in total silence, which
            // reads as the app having lost the booking. Stay on the screen and
            // say what happened — the draft is still here to retry against.
            error = message
        case let .repriced(cents):
            // Nothing was charged and the draft is intact. Ask, then pay the
            // real price if they accept — a farther shop costs more to reach,
            // and quietly charging the difference is not an option.
            repricedTo = (orderId: orderId, serviceTier: serviceTier, cents: cents)
        case .idle, .working:
            break
        }
    }
}


/// A route's end as a ride app draws it: a ring for where the trip starts, a
/// square for where it ends, ink on canvas so it reads on either map style.
/// The driver's ETA tag above the door is drawn over the map (mapOverlay).
struct RouteEndpoint: View {
    let square: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        ZStack {
            if !square {
                Circle()
                    .fill(Theme.ink.opacity(0.18))
                    .frame(width: 34, height: 34)
                    .scaleEffect(pulse ? 1.25 : 0.7)
                    .opacity(pulse ? 0 : 1)
            }
            Self.dot(square: square)
        }
        .frame(width: 34, height: 34)
        .onAppear {
            guard !square, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
        }
    }

    /// The marker itself: a dot at the door, a square at the shop. Also drawn
    /// over the Comet streak, so the streak passes under the ends.
    static func dot(square: Bool) -> some View {
        Group {
            if square {
                Rectangle().fill(Theme.ink).frame(width: 14, height: 14)
                    .overlay(Rectangle().fill(Theme.onInk).frame(width: 5, height: 5))
            } else {
                Circle().fill(Theme.ink).frame(width: 16, height: 16)
                    .overlay(Circle().fill(Theme.onInk).frame(width: 6, height: 6))
            }
        }
        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
    }

    /// The tag above the door ("Driver 4 min").
    static func caption(_ text: String) -> some View {
        Text(text)
            .font(.app(.caption).weight(.bold))
            .foregroundStyle(Theme.onInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Fits a trip into part of a map view (owner, 2026-11-23: "the map should
/// have the full view of the trip"). The options sheet covers the bottom of
/// the booking map, so centring the trip on the whole view hid the shop
/// behind the sheet and left the door at its edge.
enum RouteFraming {
    /// Room around the trip inside the open strip: more on top for the
    /// "Driver N min" bubble that sits above the door.
    static let padding = EdgeInsets(top: 64, leading: 44, bottom: 36, trailing: 44)
    /// Never closer than this, so two points a block apart still show streets.
    static let minimumMeters: Double = 450

    /// The map rect to show so every point lands inside `visible` (a rect in
    /// the map view's own points), with `padding` to spare. Its aspect is the
    /// map view's, so MapKit shows it exactly. Nil until the view is measured
    /// or when the open strip is too small to frame into.
    static func mapRect(points: [CLLocationCoordinate2D], mapSize: CGSize, visible: CGRect) -> MKMapRect? {
        guard !points.isEmpty, mapSize.width > 0, mapSize.height > 0 else { return nil }
        let box = CGRect(
            x: visible.minX + padding.leading,
            y: visible.minY + padding.top,
            width: visible.width - padding.leading - padding.trailing,
            height: visible.height - padding.top - padding.bottom
        )
        guard box.width > 60, box.height > 60 else { return nil }
        let mapPoints = points.map(MKMapPoint.init)
        let xs = mapPoints.map(\.x), ys = mapPoints.map(\.y)
        let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
        let floor = minimumMeters * MKMapPointsPerMeterAtLatitude(points[0].latitude)
        let width = max(maxX - minX, floor), height = max(maxY - minY, floor)
        // Map points per screen point: whichever side is tighter decides.
        let k = max(width / box.width, height / box.height)
        let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
        return MKMapRect(
            x: midX - box.midX * k,
            y: midY - box.midY * k,
            width: mapSize.width * k,
            height: mapSize.height * k
        )
    }

}

extension MKPolyline {
    var coordinates: [CLLocationCoordinate2D] {
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&points, range: NSRange(location: 0, length: pointCount))
        return points
    }
}
