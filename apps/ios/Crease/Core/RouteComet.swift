import SwiftUI

/// The booking map's route animation, "Comet" (owner's pick of three, 2026-12-02, after
/// Uber's: "the line highlights and it seems more fluid"): the route stays a solid accent
/// line, and a short glowing streak runs along it from the door to the shop, over and over,
/// with a car (RouteCar) at its head (owner, 2026-12-10).
///
/// Drawn by SwiftUI over the map, in screen points the map converts for it (the map follows
/// pans and zooms continuously), so each frame is one trim of one path. The line it replaces
/// grew by rebuilding the map's polyline a few points at a time, which stepped visibly.
struct RouteComet: View {
    let points: [CGPoint]
    /// When the first streak leaves the door (after the camera has framed the trip).
    let start: Date

    var body: some View {
        TimelineView(.animation) { context in
            let (from, to) = Self.window(at: context.date.timeIntervalSince(start))
            if to > from {
                let streak = Path { $0.addLines(points) }.trimmedPath(from: from, to: to)
                ZStack {
                    streak
                        .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                        .blur(radius: 5)
                    streak
                        .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    if let car = Self.car(at: context.date.timeIntervalSince(start)),
                       let place = RouteCar.place(along: points, at: car.fraction) {
                        RouteCar()
                            .rotationEffect(place.heading + .degrees(90))
                            .position(place.point)
                            .opacity(car.opacity)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// One pass: 1.6 s door to shop, then 0.5 s of plain line.
    static let crossing: Double = 1.6
    static let period: Double = 2.1
    /// The streak's length, as a share of the route.
    static let length: Double = 0.18

    /// Which stretch of the route (0…1 of its length) is lit `t` seconds after `start`.
    /// The head starts at the door and runs `length` past the shop, so the tail leaves the
    /// line instead of the streak stopping dead on the square.
    static func window(at t: Double) -> (from: Double, to: Double) {
        guard t > 0 else { return (0, 0) }
        let p = t.truncatingRemainder(dividingBy: period)
        guard p < crossing else { return (1, 1) }
        let head = easeInOut(p / crossing) * (1 + length)
        return (max(0, head - length), min(1, head))
    }

    /// The car (RouteCar) rides at the streak's head: it fades in leaving the door, stops
    /// at the shop, and fades there while the streak's tail runs in behind it.
    static func car(at t: Double) -> (fraction: Double, opacity: Double)? {
        let (from, to) = window(at: t)
        guard to > from else { return nil }
        let head = from > 0 ? from + length : to
        let arriving = max(0, head - 1) / length
        let leaving = min(1, head / 0.04)
        return (min(head, 1), max(0, min(leaving, 1 - arriving)))
    }

    static func easeInOut(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }
}
