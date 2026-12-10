import MapKit

/// Rounds the corners of the booking map's driving route (owner, 2026-12-10, after Uber's
/// map: "Can our lines on the map be smooth and rounded too?").
///
/// MapKit's route follows the street grid, so every turn is a sharp elbow, and small jogs at
/// intersections make the line look jagged. The route is first thinned (points that sit
/// within a few metres of a straight run are dropped), then each remaining corner is cut
/// back along both of its streets and joined by a curve. A corner is never cut back more
/// than half of either street it joins, so two curves cannot overlap on a short block and
/// the line still runs down the right streets.
enum RouteSmoothing {
    /// How far back from each corner, along each street, the curve starts: a share of the
    /// whole route, since the map frames the whole route and a fixed 60 m reads as a sharp
    /// elbow on a 5 km trip; never under `cornerMeters`.
    static let cornerShare: Double = 0.05
    static let cornerMeters: Double = 60
    /// Points within this many metres of a straight run are dropped first.
    static let toleranceMeters: Double = 4
    /// Points drawn along each corner's curve.
    static let curveSteps = 8

    static func smoothed(_ route: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        guard route.count > 2 else { return route }
        // Map points are a flat projection, so lengths and angles in them are true locally.
        let perMeter = MKMapPointsPerMeterAtLatitude(route[0].latitude)
        let flat = route.map { MKMapPoint($0) }.map { CGPoint(x: $0.x, y: $0.y) }
        let thinned = simplified(flat, tolerance: toleranceMeters * perMeter)
        let length = zip(thinned, thinned.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        return rounded(thinned, corner: max(cornerMeters * perMeter, length * cornerShare))
            .map { MKMapPoint(x: $0.x, y: $0.y).coordinate }
    }

    /// Each interior corner replaced by a curve that leaves the incoming street `corner`
    /// before the turn and joins the outgoing street `corner` after it (or half of either
    /// street, if that is shorter). The two ends are kept exactly.
    static func rounded(_ p: [CGPoint], corner: Double, steps: Int = curveSteps) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var out = [p[0]]
        for i in 1..<(p.count - 1) {
            let a = p[i - 1], b = p[i], c = p[i + 1]
            let inLength = distance(a, b), outLength = distance(b, c)
            guard inLength > 0, outLength > 0 else { continue }
            let cut = min(corner, inLength / 2, outLength / 2)
            let start = CGPoint(x: b.x + (a.x - b.x) / inLength * cut, y: b.y + (a.y - b.y) / inLength * cut)
            let end = CGPoint(x: b.x + (c.x - b.x) / outLength * cut, y: b.y + (c.y - b.y) / outLength * cut)
            // A quadratic curve with the corner as its control point: tangent to both
            // streets where it meets them, so the line bends without a kink.
            for s in 0...steps {
                let t = Double(s) / Double(steps), u = 1 - t
                out.append(CGPoint(
                    x: u * u * start.x + 2 * u * t * b.x + t * t * end.x,
                    y: u * u * start.y + 2 * u * t * b.y + t * t * end.y
                ))
            }
        }
        out.append(p[p.count - 1])
        return out
    }

    /// Douglas–Peucker: keeps only the points that stray more than `tolerance` from the
    /// straight line between the points kept either side of them.
    static func simplified(_ p: [CGPoint], tolerance: Double) -> [CGPoint] {
        guard p.count > 2 else { return p }
        var keep = [Bool](repeating: false, count: p.count)
        keep[0] = true
        keep[p.count - 1] = true
        var spans = [(0, p.count - 1)]
        while let (lo, hi) = spans.popLast() {
            guard hi > lo + 1 else { continue }
            var farthest = lo, gap = 0.0
            for i in (lo + 1)..<hi {
                let d = distance(p[i], fromLine: p[lo], p[hi])
                if d > gap { gap = d; farthest = i }
            }
            if gap > tolerance {
                keep[farthest] = true
                spans.append((lo, farthest))
                spans.append((farthest, hi))
            }
        }
        return p.indices.filter { keep[$0] }.map { p[$0] }
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(b.x - a.x, b.y - a.y)
    }

    private static func distance(_ p: CGPoint, fromLine a: CGPoint, _ b: CGPoint) -> Double {
        let length = distance(a, b)
        guard length > 0 else { return distance(p, a) }
        return abs((b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)) / length
    }
}
