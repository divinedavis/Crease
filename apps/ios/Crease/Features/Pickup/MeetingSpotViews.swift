import MapKit
import SwiftUI

/// The two routes on a map: the drive for whichever side is chosen, the walk,
/// the shop, and the other side as something to tap (owner, 2026-12-28).
struct MeetingMapMarks: MapContent {
    let tip: MeetingTip
    let shop: CLLocationCoordinate2D
    let meetingThere: Bool
    /// The pin screen draws its own pin at the map's centre.
    let showsDoorPin: Bool
    let onTap: () -> Void

    var body: some MapContent {
        MapPolyline(coordinates: RouteSmoothing.smoothed(meetingThere ? tip.spotRoute : tip.doorRoute))
            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        if meetingThere {
            MapPolyline(coordinates: tip.walk)
                .stroke(Theme.ink, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [0.1, 7]))
        }
        Annotation("Cleaner", coordinate: shop, anchor: .center) { RouteEndpoint(square: true) }
        Annotation("", coordinate: meetingThere ? tip.door : tip.spot.coordinate, anchor: .center) {
            otherSide
        }
        if showsDoorPin {
            Annotation("", coordinate: meetingThere ? tip.spot.coordinate : tip.door, anchor: .bottom) {
                Image(systemName: "mappin.circle.fill")
                    .font(.app(size: 38))
                    .foregroundStyle(Theme.onInk, Theme.ink)
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The spot not chosen: a small ring, with what crossing would save beside
    /// it until they have crossed.
    private var otherSide: some View {
        Button(action: onTap) {
            Circle()
                .fill(Theme.raised)
                .strokeBorder(Theme.accent, lineWidth: 3)
                .frame(width: 16, height: 16)
                .frame(width: 44, height: 44)
                .overlay(alignment: .leading) {
                    if !meetingThere {
                        VStack(spacing: 0) {
                            Text("Save \(tip.savedMinutes) min")
                                .font(.app(.subheadline).weight(.bold))
                                .foregroundStyle(Theme.ink)
                            Text("\(tip.walkMinutes) min walk")
                                .font(.app(.caption).weight(.medium))
                                .foregroundStyle(Theme.ink)
                        }
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                        .offset(x: 40, y: -18)
                    }
                }
        }
        .buttonStyle(.plain)
        // The card under the map says the same and is where VoiceOver acts.
        .accessibilityHidden(true)
    }
}

/// The chosen meeting place and its drive, and the way to switch.
struct MeetingChoice: View {
    let tip: MeetingTip
    let doorName: String
    let driveLabel: String
    let meetingThere: Bool
    let onSwitch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(meetingThere ? tip.spot.line1 : doorName)
                        .font(.app(.headline))
                        .foregroundStyle(Theme.ink)
                    Text(meetingThere ? "\(tip.walkMinutes) min walk from your door" : "At your door")
                        .font(.app(.footnote))
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(meetingThere ? tip.spotMinutes : tip.doorMinutes) min")
                        .font(.app(.headline).monospacedDigit())
                        .foregroundStyle(meetingThere ? Theme.accent : Theme.ink)
                        .contentTransition(.numericText())
                    Text(driveLabel)
                        .font(.app(.footnote))
                        .foregroundStyle(Theme.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)

            Button(action: onSwitch) {
                Label(meetingThere ? "Use my door instead" : "Walk \(tip.walkMinutes) min, save \(tip.savedMinutes) min",
                      systemImage: meetingThere ? "arrow.uturn.backward" : "figure.walk")
                    .font(.app(.subheadline).weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("meeting-switch")
        }
        .outlineCard(padding: 14)
    }
}

/// Where the driver bringing the clothes home should meet them.
///
/// The door stays the answer unless they change it here, and only the two
/// places compared can be picked: the order's address was fixed when it was
/// paid for, and the server refuses a spot more than a short walk from it.
struct MeetDriverView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tip: MeetingTip
    let doorName: String
    let shop: CLLocationCoordinate2D
    let onConfirm: (MeetingSpot?) -> Void

    @State private var meetingThere: Bool
    @State private var camera: MapCameraPosition = .automatic
    @State private var routeOnScreen: [CGPoint] = []
    @State private var cometStart = Date.distantFuture

    init(tip: MeetingTip, doorName: String, shop: CLLocationCoordinate2D, chosen: Bool,
         onConfirm: @escaping (MeetingSpot?) -> Void) {
        self.tip = tip
        self.doorName = doorName
        self.shop = shop
        self.onConfirm = onConfirm
        _meetingThere = State(initialValue: chosen)
    }

    var body: some View {
        GeometryReader { g in
            MapReader { proxy in
                Map(position: $camera, interactionModes: [.pan, .zoom]) {
                    MeetingMapMarks(tip: tip, shop: shop, meetingThere: meetingThere, showsDoorPin: true) { toggle() }
                }
                .mapStyle(.standard(pointsOfInterest: .including([.cafe, .restaurant])))
                .onMapCameraChange(frequency: .continuous) { _ in locate(proxy) }
                .onChange(of: cometStart) { _, _ in locate(proxy) }
                .overlay {
                    if !reduceMotion, routeOnScreen.count > 1 {
                        RouteComet(points: routeOnScreen, start: cometStart)
                    }
                }
            }
            .onAppear { frame(in: g.size) }
            .onChange(of: g.size) { _, size in frame(in: size) }
        }
        .overlay(alignment: .topLeading) {
            CircleIconButton(symbol: "xmark", label: "Close") { dismiss() }
                .padding(16)
        }
        .safeAreaInset(edge: .bottom) { sheet }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where should we meet you?")
                .font(.app(.title2).weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            MeetingChoice(tip: tip, doorName: doorName, driveLabel: "Drive from cleaner",
                          meetingThere: meetingThere) { toggle() }
            Button {
                onConfirm(meetingThere ? tip.spot : nil)
                dismiss()
            } label: {
                Text("Confirm meeting point").frame(maxWidth: .infinity)
            }
            .buttonStyle(InkButtonStyle())
        }
        .padding(20)
        .background(Theme.canvas)
    }

    private func toggle() {
        withAnimation(Motion.snappy) { meetingThere.toggle() }
        cometStart = Date().addingTimeInterval(0.3)
    }

    private func locate(_ proxy: MapProxy) {
        routeOnScreen = (meetingThere ? tip.spotRoute : tip.doorRoute).compactMap { proxy.convert($0, to: .local) }
    }

    private func frame(in size: CGSize) {
        // The whole drive when the shop is close; otherwise the streets round
        // the door, since from two miles up both sides are the same dot.
        let isClose = MKMapPoint(shop).distance(to: MKMapPoint(tip.door)) <= 1200
        let streets = MKCoordinateRegion(center: tip.door, latitudinalMeters: 700, longitudinalMeters: 500)
        let drive = isClose ? tip.doorRoute + tip.spotRoute + [shop] : [
            CLLocationCoordinate2D(latitude: tip.door.latitude + streets.span.latitudeDelta / 2,
                                   longitude: tip.door.longitude + streets.span.longitudeDelta / 2),
            CLLocationCoordinate2D(latitude: tip.door.latitude - streets.span.latitudeDelta / 2,
                                   longitude: tip.door.longitude - streets.span.longitudeDelta / 2),
        ]
        // Mirrored east to west about the door, which keeps it in the middle
        // and leaves room beside it for "Save 3 min".
        let points = drive + drive.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: 2 * tip.door.longitude - $0.longitude)
        } + [tip.door, tip.spot.coordinate]
        if let rect = RouteFraming.mapRect(points: points, mapSize: size, visible: CGRect(origin: .zero, size: size)) {
            camera = .rect(rect)
        }
        cometStart = Date().addingTimeInterval(0.8)
    }
}
