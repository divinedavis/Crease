import SwiftUI

/// A small top-down car on the booking map (owner, 2026-12-10: "put cars on the map too").
///
/// One car, the courier's trip: it rides at the head of the Comet streak from the door to
/// the shop and turns with the road. Crease has no feed of drivers near the customer
/// (DoorDash Drive does not share one), so the map shows the trip the order will take and
/// never a scatter of cars that would read as drivers waiting nearby.
///
/// Drawn pointing up; the map overlay turns it to the road's heading.
struct RouteCar: View {
    static let size = CGSize(width: 15, height: 30)

    var body: some View {
        let w = Self.size.width, h = Self.size.height
        ZStack {
            // Body.
            RoundedRectangle(cornerRadius: w * 0.42, style: .continuous)
                .fill(Theme.ink)
            // Windscreen, roof and rear window.
            VStack(spacing: h * 0.05) {
                UnevenRoundedRectangle(topLeadingRadius: w * 0.3, topTrailingRadius: w * 0.3, style: .continuous)
                    .fill(Theme.onInk.opacity(0.85))
                    .frame(width: w * 0.72, height: h * 0.2)
                RoundedRectangle(cornerRadius: w * 0.15, style: .continuous)
                    .fill(Theme.onInk.opacity(0.18))
                    .frame(width: w * 0.62, height: h * 0.28)
                UnevenRoundedRectangle(bottomLeadingRadius: w * 0.25, bottomTrailingRadius: w * 0.25, style: .continuous)
                    .fill(Theme.onInk.opacity(0.6))
                    .frame(width: w * 0.66, height: h * 0.12)
            }
            .offset(y: -h * 0.02)
            // Headlights.
            HStack(spacing: w * 0.36) {
                Capsule().fill(Theme.onInk)
                Capsule().fill(Theme.onInk)
            }
            .frame(width: w * 0.74, height: h * 0.035)
            .offset(y: -h * 0.455)
        }
        .frame(width: w, height: h)
        .shadow(color: .black.opacity(0.35), radius: 2.5, y: 1.5)
        .accessibilityHidden(true)
    }

    /// Where along `points` the car sits at `fraction` (0 = first point, 1 = last) of the
    /// line's length, and which way it faces (0 = east, clockwise, in screen points). The
    /// heading is taken across a short stretch either side, so the car turns smoothly
    /// through a rounded corner rather than snapping between its tiny segments.
    static func place(along points: [CGPoint], at fraction: Double) -> (point: CGPoint, heading: Angle)? {
        guard points.count > 1 else { return nil }
        var lengths = [0.0]
        for i in 1..<points.count {
            lengths.append(lengths[i - 1] + RouteSmoothing.distance(points[i - 1], points[i]))
        }
        let total = lengths[lengths.count - 1]
        guard total > 0 else { return nil }
        func at(_ distance: Double) -> CGPoint {
            let d = min(max(distance, 0), total)
            var i = 1
            while i < lengths.count - 1, lengths[i] < d { i += 1 }
            let span = lengths[i] - lengths[i - 1]
            let t = span > 0 ? (d - lengths[i - 1]) / span : 0
            let a = points[i - 1], b = points[i]
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        let here = min(max(fraction, 0), 1) * total
        let look = min(8, total / 2)
        let behind = at(here - look), ahead = at(here + look)
        return (at(here), .radians(atan2(ahead.y - behind.y, ahead.x - behind.x)))
    }
}
