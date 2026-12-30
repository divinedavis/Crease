import MapKit
import SwiftUI

/// Drop the pin exactly where the courier should stand.
///
/// Geocoded addresses land on the centroid of a building, which for a corner
/// shop or a large block can be the wrong door entirely. Letting the customer
/// nudge the pin is the difference between a courier arriving and a courier
/// calling — and the map moves under a fixed pin rather than the pin moving on
/// the map, which is the interaction people already know.
struct PinConfirmView: View {
    @Environment(\.dismiss) private var dismiss

    let address: ResolvedAddress
    /// The shop the bag is going to, for "cross the street and save 3 min".
    /// Nil simply means no such tip.
    let shop: CLLocationCoordinate2D?
    /// Open on where the customer is standing rather than on the address.
    ///
    /// Edit Pin at checkout is "send the driver to me", and a saved address can
    /// carry a point nowhere near its door — four of the first six saved rows
    /// held the map's Brooklyn fallback, two miles from 251 DeKalb. A typed
    /// address keeps opening on itself: whoever searched for it may be booking
    /// a pickup somewhere they are not.
    let startsAtCurrentLocation: Bool
    /// Back (the button or a swipe in from the left edge, owner 2026-12-14: "I
    /// need to be able to swipe left from here to go back to the previous
    /// screen"). In a booking that is the address search one step back; left
    /// nil (checkout's Edit pin sheet) it just closes this screen.
    let onBack: (() -> Void)?
    let onConfirm: (ResolvedAddress, String) -> Void

    @StateObject private var location = LocationProvider()
    @State private var camera: MapCameraPosition
    @State private var centre: CLLocationCoordinate2D
    /// The street address under the pin, so what the courier is told always
    /// matches where the pin is. Moving the pin used to change only the
    /// coordinate and leave the old street on the order.
    @State private var underPin: ResolvedAddress
    @State private var isGeocoding = false
    @State private var geocoder = CLGeocoder()
    @State private var movedToCurrentLocation = false
    @State private var notes = ""
    @State private var isDragging = false
    /// The pin's ground ring, pulsing while the map is still.
    @State private var pulse = false
    @State private var zoomedIn = false
    /// A quicker place to meet, for where the pin was when it settled.
    @State private var tip: MeetingTip?
    /// Whether the pin has been moved to it. The door it belongs to is `home`.
    @State private var meetingThere = false
    @State private var home: ResolvedAddress?
    /// A spot chosen on an earlier visit to this screen, until the pin moves.
    @State private var keptSpot: MeetingSpot?
    @State private var routeOnScreen: [CGPoint] = []
    @State private var cometStart = Date.distantFuture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        address: ResolvedAddress,
        shop: CLLocationCoordinate2D? = nil,
        startsAtCurrentLocation: Bool = false,
        onBack: (() -> Void)? = nil,
        onConfirm: @escaping (ResolvedAddress, String) -> Void
    ) {
        self.address = address
        self.shop = shop
        self.startsAtCurrentLocation = startsAtCurrentLocation
        self.onBack = onBack
        self.onConfirm = onConfirm
        // Where the customer is, from the start, when the phone already knows:
        // opening on the saved address and jumping a second later read as the
        // map starting "some random place".
        let start = startsAtCurrentLocation ? (LocationProvider.lastKnown ?? address.coordinate) : address.coordinate
        _centre = State(initialValue: start)
        _underPin = State(initialValue: address)
        _keptSpot = State(initialValue: address.spot)
        // Opens a few blocks out and flies in once on screen, the ride-app
        // "confirm pickup spot" move: you see where you are, then the corner.
        _camera = State(initialValue: Self.region(start, span: 0.018))
        _movedToCurrentLocation = State(initialValue: startsAtCurrentLocation && LocationProvider.lastKnown != nil)
    }

    /// The pin's point once the map stops moving; nil mid-drag.
    private var settledPoint: PinPoint? { isDragging ? nil : PinPoint(centre) }

    private static func region(_ centre: CLLocationCoordinate2D, span: Double = 0.003) -> MapCameraPosition {
        .region(MKCoordinateRegion(
            center: centre,
            span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)
        ))
    }

    var body: some View {
        ZStack(alignment: .top) {
            MapReader { proxy in
                Map(position: $camera) {
                    if let tip, let shop {
                        MeetingMapMarks(tip: tip, shop: shop, meetingThere: meetingThere, showsDoorPin: false) { toggleSpot() }
                    }
                }
                    .mapStyle(.standard(pointsOfInterest: .including([.cafe, .restaurant])))
                    .onMapCameraChange(frequency: .continuous) { context in
                        centre = context.camera.centerCoordinate
                        locateRoute(proxy)
                        if !isDragging { withAnimation(.easeOut(duration: 0.15)) { isDragging = true } }
                    }
                    .onMapCameraChange(frequency: .onEnd) { context in
                        centre = context.camera.centerCoordinate
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { isDragging = false }
                        dropTipIfMoved()
                    }
                    .onChange(of: cometStart) { _, _ in locateRoute(proxy) }
                    .overlay {
                        if tip != nil, !reduceMotion, !isDragging, routeOnScreen.count > 1 {
                            RouteComet(points: routeOnScreen, start: cometStart)
                        }
                    }
                    // Drawn on the map itself, tip on the map's centre, so the
                    // point under the pin IS the camera's centre coordinate —
                    // the one the courier is sent to. It used to be laid out
                    // separately in the space above the sheet and nudged up a
                    // guessed 60 pt while the map filled the whole screen, so
                    // the pin floated about a quarter of a screen above the
                    // real point (owner, 2026-11-22: "the pin should do a
                    // better job of being at the actual address").
                    .overlay {
                        pin
                            .frame(height: 0, alignment: .bottom)
                            .allowsHitTesting(false)
                    }
                    // Down to the sheet, plus enough to sit behind its rounded
                    // corners, so the centre stays in view on a small phone
                    // instead of under the sheet.
                    .ignoresSafeArea(edges: .top)
                    .padding(.bottom, -36)
            }
            // Geocode only once the map settles, keyed on the point so a new
            // drag cancels the lookup for the old one. Apple throttles
            // reverse geocoding; one call per settled pin stays well inside it.
            .task(id: settledPoint, priority: .userInitiated) {
                guard let settledPoint, !meetingThere else { return }
                // Where the screen opened is the address it was handed; a
                // geocode of that same point can come back a door or two off
                // ("3 Hanson Pl" for "1 Hanson Pl") and rewrite a typed street.
                if settledPoint == PinPoint(address.coordinate) {
                    underPin = address
                } else if metres(centre, underPin.coordinate) > 2 {
                    // Zooming can shift the centre by a hair; that is not a
                    // new door and must not rewrite a typed street.
                    await lookUpAddress(at: centre)
                }
                await lookAcrossTheStreet()
            }

            header
        }
        .safeAreaInset(edge: .bottom) { sheet }
        .edgeSwipeBack { goBack() }
        .task {
            guard !zoomedIn else { return }
            zoomedIn = true
            try? await Task.sleep(for: .milliseconds(250))
            if reduceMotion { camera = Self.region(centre); return }
            withAnimation(.easeInOut(duration: 1.1)) { camera = Self.region(centre) }
        }
    }

    private var pin: some View {
        VStack(spacing: 0) {
            Image(systemName: "mappin.circle.fill")
                .font(.app(size: 38))
                .foregroundStyle(Theme.onInk, Theme.ink)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                // Lifts while the map moves, so the pin reads as hovering over
                // the map rather than stuck to it.
                .offset(y: isDragging ? -10 : 0)
            Rectangle()
                .fill(.black.opacity(0.25))
                .frame(width: 3, height: isDragging ? 14 : 6)
                .blur(radius: 1)
                .background {
                    // Where the pin meets the street: a ring that ripples out
                    // while the map is still, and stops when it is dragged.
                    Circle()
                        .stroke(Theme.ink.opacity(0.5), lineWidth: 2)
                        .frame(width: 44, height: 44)
                        .scaleEffect(pulse ? 1 : 0.2)
                        .opacity(pulse && !isDragging ? 0 : (isDragging ? 0 : 0.8))
                        .offset(y: 3)
                }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) { pulse = true }
        }
    }

    private func goBack() {
        if let onBack { onBack() } else { dismiss() }
    }

    private var header: some View {
        HStack {
            Button { goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.app(.body).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Theme.raised, in: Circle())
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            }
            .accessibilityLabel("Back")
            Spacer()
            if location.coordinate != nil {
                Button { recentre() } label: {
                    Image(systemName: "location.fill")
                        .font(.app(.body).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44)
                        .background(Theme.raised, in: Circle())
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                }
                .accessibilityLabel("Move pin to my location")
            }
        }
        .padding(.horizontal, 16)
        .onAppear {
            location.requestIfNeeded()
            // Picked from the search: its column is covering the screen.
            Task { await ColumnCurtain.shared.lift(after: ColumnCurtain.arrival) }
        }
        // The first fix lands a beat after the sheet opens. Jump to it once —
        // only once, so a later fix never yanks the map out from under a
        // customer already dragging it to their door.
        .onChange(of: location.coordinate.map(PinPoint.init)) { _, _ in
            guard startsAtCurrentLocation, !movedToCurrentLocation else { return }
            movedToCurrentLocation = true
            recentre()
        }
    }

    // MARK: - Meeting across the street

    private func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        MKMapPoint(a).distance(to: MKMapPoint(b))
    }

    /// Looks for a quicker side of the street once the pin has rested. A few
    /// route lookups per resting place, none while it is being dragged.
    private func lookAcrossTheStreet() async {
        guard let shop, underPin.isDeliverable, tip == nil else { return }
        let door = centre
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled else { return }
        let found = await MeetingSpotFinder.find(door: door, shop: shop, toShop: true)
        guard !Task.isCancelled, let found, metres(door, centre) < 5 else { return }
        home = underPin
        home?.coordinate = door
        withAnimation(Motion.settle) { tip = found }
        if let keptSpot, metres(keptSpot.coordinate, found.spot.coordinate) < 40 {
            toggleSpot()
        } else {
            frame(on: door)
        }
    }

    private func toggleSpot() {
        guard let tip else { return }
        keptSpot = nil
        withAnimation(Motion.snappy) { meetingThere.toggle() }
        frame(on: meetingThere ? tip.spot.coordinate : tip.door)
        AccessibilityNotification.Announcement(meetingThere
            ? "Meeting at \(tip.spot.line1). \(tip.spotMinutes) minute drive to the cleaner."
            : "Meeting at your door.").post()
    }

    /// Both ends of the walk and as much of the drive as fits, with the pin's
    /// point still at the centre: that is the point that gets confirmed.
    private func frame(on point: CLLocationCoordinate2D) {
        guard let tip else { return }
        let reach = (tip.doorRoute + tip.spotRoute).map { abs($0.latitude - point.latitude) }.max() ?? 0
        let span = min(max(reach * 2.5, 0.004), 0.011)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8)) { camera = Self.region(point, span: span) }
        cometStart = Date().addingTimeInterval(1)
    }

    /// The customer moved the map themselves: the pin is a new door, and what
    /// was worked out for the old one is no longer true.
    private func dropTipIfMoved() {
        guard let tip else {
            if metres(centre, address.coordinate) > 6 { keptSpot = nil }
            return
        }
        guard metres(centre, meetingThere ? tip.spot.coordinate : tip.door) > 6 else { return }
        withAnimation(Motion.snappy) {
            self.tip = nil
            meetingThere = false
        }
        home = nil
        keptSpot = nil
        routeOnScreen = []
    }

    private func locateRoute(_ proxy: MapProxy) {
        guard let tip else { return }
        routeOnScreen = (meetingThere ? tip.spotRoute : tip.doorRoute).compactMap { proxy.convert($0, to: .local) }
    }

    /// What Confirm hands back. The address is always the door, so what is
    /// saved, and where the clean clothes go, never becomes a street corner.
    private var picked: ResolvedAddress {
        if meetingThere, let tip, var door = home {
            door.spot = tip.spot
            return door
        }
        var door = underPin
        door.coordinate = centre
        door.spot = keptSpot.flatMap { metres($0.coordinate, centre) <= MeetingSpotFinder.maxMeters && tip == nil ? $0 : nil }
        return door
    }

    private func recentre() {
        guard let here = location.coordinate else { return }
        withAnimation { camera = Self.region(here) }
        centre = here
    }

    private func lookUpAddress(at point: CLLocationCoordinate2D) async {
        isGeocoding = true
        defer { isGeocoding = false }
        // One geocoder for the screen; a new drag cancels the lookup in flight
        // rather than leaving it to finish for a point nobody wants any more.
        geocoder.cancelGeocode()
        let placemarks = try? await geocoder.reverseGeocodeLocation(
            CLLocation(latitude: point.latitude, longitude: point.longitude)
        )
        guard !Task.isCancelled else { return }
        underPin = ResolvedAddress.underPin(placemarks?.first, at: point, fallback: address)
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule()
                .fill(Theme.line)
                .frame(width: 40, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

            NumberedStepper(current: 1)

            Text("Set your pickup point")
                .font(.app(.title2).weight(.bold))
            if let tip, let home {
                MeetingChoice(tip: tip, doorName: home.line1, driveLabel: "Drive to cleaner",
                              meetingThere: meetingThere) { toggleSpot() }
            } else {
                Text("Move the map so the pin sits where the driver should meet you.")
                    .font(.app(.subheadline))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // No street address on this screen: the pin is the answer. The
            // street under it is still looked up quietly, because Uber Direct
            // needs an address string with every booking and geocodes the
            // drop-off address itself (see underPin).
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "doc.text.fill")
                    .font(.app(size: 20).weight(.semibold))
                    .foregroundStyle(Theme.glyph)
                    .frame(width: 24)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                TextField("Buzzer, floor, or where to meet you", text: $notes, axis: .vertical)
                    .lineLimit(1...3)
                    .accessibilityLabel("Access notes for the driver")
            }
            .softCard(padding: 16)

            Button {
                onConfirm(picked, notes)
            } label: {
                Text("Confirm pickup point")
                    .frame(maxWidth: .infinity)
            }
            // Never confirm a street that belongs to where the pin used to be.
            .disabled(isDragging || isGeocoding || !underPin.isDeliverable)
            .buttonStyle(InkButtonStyle())
            .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .background(Theme.canvas)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 16, y: -4)
        .ignoresSafeArea(edges: .bottom)
    }
}

/// A coordinate that can key `.task(id:)` and `.onChange`. Rounded to ~1 m so
/// float noise from the map's own camera updates does not restart a lookup.
struct PinPoint: Equatable {
    let lat: Int
    let lng: Int
    init(_ c: CLLocationCoordinate2D) {
        lat = Int((c.latitude * 100_000).rounded())
        lng = Int((c.longitude * 100_000).rounded())
    }
}

extension ResolvedAddress {
    /// The street a reverse geocode found under the pin.
    ///
    /// Falls back to the address the screen opened with when the lookup gives
    /// nothing usable — offline, throttled, or a pin dropped in a park — so the
    /// customer can still confirm the point by hand rather than being stuck.
    static func underPin(
        _ placemark: CLPlacemark?,
        at point: CLLocationCoordinate2D,
        fallback: ResolvedAddress
    ) -> ResolvedAddress {
        guard let placemark, let street = placemark.thoroughfare else {
            var kept = fallback
            kept.coordinate = point
            return kept
        }
        let line1 = [placemark.subThoroughfare, street].compactMap { $0 }.joined(separator: " ")
        let found = ResolvedAddress(
            line1: line1,
            city: placemark.locality ?? fallback.city,
            state: placemark.administrativeArea ?? fallback.state,
            postalCode: placemark.postalCode ?? fallback.postalCode,
            coordinate: point
        )
        if found.isDeliverable { return found }
        var kept = fallback
        kept.coordinate = point
        return kept
    }
}
