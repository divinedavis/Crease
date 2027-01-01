import SwiftUI
import UIKit

/// The day's first launch (owner, 2026-12-31: "Can our splash page show like
/// this but carrying laundry?", then "I like it"): a laundry bag hops out of
/// the cleaner's door onto the courier's scooter, they ride down the block to
/// a brownstone, and a pin drops at the door. `SplashView` owns the word, the
/// mark and the exit; this file is the street above them and when it plays.
enum CourierSplash {
    // Timings from the approved video (seconds from first frame).
    static let hopStart: TimeInterval = 0.2
    static let hopLength: TimeInterval = 0.55
    static let rideStart: TimeInterval = 0.95
    static let rideLength: TimeInterval = 1.45
    static let pinStart: TimeInterval = 2.15
    static let wordStart: TimeInterval = 0.95
    static let wordOutStart: TimeInterval = 2.75
    static let drawStart: TimeInterval = 2.85
    static let pressStart: TimeInterval = 3.35
    /// The street is gone before the mark flies, so they never cross.
    static let streetOutStart: TimeInterval = 3.4
    static let streetOutLength: TimeInterval = 0.35
    static let introLength: TimeInterval = 3.75
    /// A skipped scene fades this fast into the finished mark.
    static let skipLength: TimeInterval = 0.3

    static let lastPlayedKey = "splash.courier.lastPlayed"

    /// The whole scene plays once a day; every other launch gets the short
    /// splash, so opening the app again never costs five seconds.
    static func isDue(lastPlayed: Date?, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let lastPlayed else { return true }
        return !calendar.isDate(lastPlayed, inSameDayAs: now)
    }

    static func shouldPlay(
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> Bool {
        #if DEBUG
        // UI tests launch the app dozens of times and time it; only the one
        // that is about this scene asks for it.
        if arguments.contains("-uiTestCourierSplash") { return true }
        if arguments.contains(where: { $0.hasPrefix("-uiTest") }) { return false }
        #endif
        return isDue(lastPlayed: defaults.object(forKey: lastPlayedKey) as? Date)
    }

    static func markPlayed(defaults: UserDefaults = .standard, now: Date = .now) {
        defaults.set(now, forKey: lastPlayedKey)
    }
}

/// The street's measurements, in points on a 402-point-wide screen; the scene
/// is scaled to the real width.
enum Street {
    static let designWidth: CGFloat = 402
    /// Everything runs down to the right at this slope: the shop fronts, the
    /// kerb and the scooter's own wheels were all drawn at it.
    static let slope: CGFloat = 0.25
    /// Where the building line and the scooter's wheels cross x = 0.
    static let buildingLine: CGFloat = 392
    static let wheelLine: CGFloat = 468
    /// The road stops inside the solid strip at the foot of the scene
    /// (`fadeEnd` to `sceneHeight`), or its slanted edge shows by the word.
    static let roadDepth: CGFloat = 200
    static let fadeEnd: CGFloat = 590
    static let sceneHeight: CGFloat = 700
    /// How far the block slides past.
    static let ride: CGFloat = 628
    /// The far skyline moves slower than the street.
    static let skylineRate: CGFloat = 0.45
    /// The word and the mark share this centre, under the street.
    static let markCentre: CGFloat = 630
    /// The pictures' squares.
    static let building: CGFloat = 389
    static let courier: CGFloat = 184
    /// The rear wheel's place on screen.
    static let wheelX: CGFloat = 112

    static func travel(_ distance: CGFloat) -> CGSize {
        CGSize(width: -distance, height: -distance * slope)
    }

    static func y(_ line: CGFloat, at x: CGFloat) -> CGFloat { line + x * slope }

    static func scale(for width: CGFloat) -> CGFloat { width > 0 ? width / designWidth : 1 }
}

/// The street itself. Two slabs slide (the block and the skyline behind it);
/// the courier stays put and bounces, which is what reads as riding.
struct CourierScene: View {
    @State private var started = false
    @State private var shown = false
    @State private var riding = false
    @State private var pinned = false
    @State private var rumble = false
    @State private var gone = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Skyline()
                .offset(riding ? Street.travel(Street.ride * Street.skylineRate) : .zero)
            Ground()
            block
                .offset(riding ? Street.travel(Street.ride) : .zero)
            edges
            Chevrons(started: started)
            rider
        }
        .frame(width: Street.designWidth, height: 600, alignment: .topLeading)
        .opacity(shown ? 1 : 0)
        .opacity(gone ? 0 : 1)
        .accessibilityHidden(true)
        .onAppear(perform: play)
    }

    private func play() {
        started = true
        withAnimation(.easeOut(duration: 0.25)) { shown = true }
        withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: CourierSplash.rideLength).delay(CourierSplash.rideStart)) { riding = true }
        withAnimation(.easeInOut(duration: 0.09).repeatCount(13, autoreverses: true).delay(CourierSplash.rideStart + 0.1)) { rumble = true }
        withAnimation(.spring(duration: 0.45, bounce: 0.35).delay(CourierSplash.pinStart)) { pinned = true }
        withAnimation(.easeIn(duration: CourierSplash.streetOutLength).delay(CourierSplash.streetOutStart)) { gone = true }
    }

    // MARK: The block

    /// Everything fixed to the pavement, placed once and slid as one.
    private var block: some View {
        ZStack(alignment: .topLeading) {
            Pavement()
            building("house", x: -318, anchor: CGPoint(x: 216, y: 836))
            tree(x: -56, scale: 1)
            building("shop", x: 28, anchor: CGPoint(x: 95, y: 815))
            tree(x: 358, scale: 0.9)
            building("house", x: 420, anchor: CGPoint(x: 216, y: 836))
                .saturation(0.62)
                .brightness(0.06)
            tree(x: 682, scale: 1.05)
            building("house", x: 790, anchor: CGPoint(x: 216, y: 836))
            tree(x: 1090, scale: 0.9)
            pin(x: 902)
        }
    }

    /// `anchor` is the front left corner of the building's base, in the
    /// picture's own 1024-point square; it stands on the building line.
    private func building(_ name: String, x: CGFloat, anchor: CGPoint) -> some View {
        let k = Street.building / 1024
        return Image("Splash/\(name)")
            .resizable()
            .frame(width: Street.building, height: Street.building)
            .background(alignment: .bottom) {
                SoftShadow(opacity: 0.3)
                    .frame(width: 340, height: 120)
                    .offset(x: 14, y: -8)
            }
            .modifier(NightDimming())
            .offset(x: x - anchor.x * k, y: Street.y(Street.buildingLine, at: x) - 62 - anchor.y * k)
    }

    private func tree(x: CGFloat, scale: CGFloat) -> some View {
        Tree()
            .modifier(NightDimming())
            .scaleEffect(scale, anchor: UnitPoint(x: 0.5, y: 122 / 130))
            .offset(x: x - 45, y: Street.y(Street.buildingLine, at: x) - 34 - 122)
    }

    private func pin(x: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            SoftShadow(opacity: 0.45)
                .frame(width: 34, height: 11)
                .offset(y: 4)
                .opacity(pinned ? 1 : 0)
            DoorPin()
                .frame(width: 48, height: 72)
                .offset(y: pinned ? 0 : -90)
                .opacity(pinned ? 1 : 0)
        }
        .frame(width: 60, height: 80, alignment: .bottom)
        .offset(x: x - 30, y: Street.y(Street.buildingLine, at: x) - 68)
    }

    // MARK: The courier

    private var rider: some View {
        let k = Street.courier / 1024
        let x = Street.wheelX - 366 * k
        let y = Street.y(Street.wheelLine, at: Street.wheelX) - 870 * k - 20
        return ZStack(alignment: .topLeading) {
            SoftShadow(opacity: 0.55)
                .frame(width: 118, height: 30)
                .rotationEffect(.degrees(14))
                .offset(x: 48, y: 150)
            ZStack(alignment: .topLeading) {
                bag
                Image("Splash/courier").resizable()
            }
            .frame(width: Street.courier, height: Street.courier)
            .keyframeAnimator(initialValue: Lean(), trigger: started) { view, lean in
                view.rotationEffect(.degrees(lean.degrees), anchor: UnitPoint(x: 0.53, y: 0.88))
                    .offset(y: lean.dip)
            } keyframes: { _ in
                KeyframeTrack(\.dip) {
                    LinearKeyframe(0, duration: CourierSplash.hopStart + CourierSplash.hopLength)
                    CubicKeyframe(3.5, duration: 0.09)
                    CubicKeyframe(-1, duration: 0.1)
                    CubicKeyframe(0, duration: 0.1)
                }
                KeyframeTrack(\.degrees) {
                    LinearKeyframe(0, duration: CourierSplash.rideStart + 0.05)
                    CubicKeyframe(-3.2, duration: 0.4)   // pulls away
                    CubicKeyframe(0, duration: 0.35)
                    CubicKeyframe(2.4, duration: 0.35)   // brakes
                    CubicKeyframe(0, duration: 0.35)
                }
            }
            .offset(y: rumble ? 1.1 : 0)
        }
        .offset(x: x, y: y)
    }

    /// Drawn in the same square as the courier, so its resting place is zero.
    private var bag: some View {
        Image("Splash/bag")
            .resizable()
            .keyframeAnimator(initialValue: Hop(), trigger: started) { view, hop in
                view.scaleEffect(x: hop.size * (1 + hop.squash), y: hop.size * (1 - hop.squash),
                                 anchor: UnitPoint(x: 325.0 / 1024, y: 530.0 / 1024))
                    .rotationEffect(.degrees(hop.turn), anchor: UnitPoint(x: 325.0 / 1024, y: 400.0 / 1024))
                    .offset(x: hop.x, y: hop.y)
                    .opacity(hop.opacity)
            } keyframes: { _ in
                let wait = CourierSplash.hopStart, fly = CourierSplash.hopLength
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: wait)
                    LinearKeyframe(1, duration: 0.07)
                }
                KeyframeTrack(\.x) {
                    LinearKeyframe(Hop.door.x, duration: wait)
                    LinearKeyframe(0, duration: fly)
                }
                KeyframeTrack(\.y) {
                    LinearKeyframe(Hop.door.y, duration: wait)
                    LinearKeyframe(-88, duration: fly * 0.48, timingCurve: .easeOut)
                    LinearKeyframe(0, duration: fly * 0.52, timingCurve: .easeIn)
                }
                KeyframeTrack(\.size) {
                    LinearKeyframe(0.55, duration: wait)
                    LinearKeyframe(1, duration: fly * 0.6, timingCurve: .easeOut)
                }
                KeyframeTrack(\.turn) {
                    LinearKeyframe(0, duration: wait)
                    CubicKeyframe(12, duration: fly * 0.45)
                    CubicKeyframe(0, duration: fly * 0.55)
                }
                KeyframeTrack(\.squash) {
                    LinearKeyframe(0, duration: wait + fly)
                    CubicKeyframe(0.12, duration: 0.09)
                    CubicKeyframe(-0.05, duration: 0.11)
                    CubicKeyframe(0, duration: 0.12)
                }
            }
    }

    /// The top and bottom of the street dissolve into the splash's colour,
    /// so there is no edge between the scene and the word.
    private var edges: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [StreetColor.canvas, StreetColor.canvas.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 190)
            Spacer(minLength: 0)
            LinearGradient(colors: [StreetColor.canvas.opacity(0), StreetColor.canvas], startPoint: .top, endPoint: .bottom)
                .frame(height: 105)
            StreetColor.canvas.frame(height: Street.sceneHeight - Street.fadeEnd)
        }
        .frame(width: Street.designWidth, height: Street.sceneHeight)
    }

    private struct Lean {
        var degrees = 0.0
        var dip: CGFloat = 0
    }

    private struct Hop {
        /// From the bag's place on the rack back to the shop's door.
        static let door = CGPoint(x: 150, y: -6)
        var x = door.x
        var y = door.y
        var size: CGFloat = 0.55
        var squash: CGFloat = 0
        var turn = 0.0
        var opacity = 0.0
    }
}

// MARK: - Pieces

private enum StreetColor {
    static let canvas = Color("SplashBackground")
    static let pavement = pair(0xF1E2D3, 0x3A2C26)
    static let kerb = pair(0xDCC6B2, 0x1F1713)
    static let joint = pair(0xE2CFBD, 0x2C211C)
    static let road = pair(0xFBEDE0, 0x241B17)
    static let dash = pair(0xEBD7C5, 0x4A3930)
    static let tower = pair(0xF6E6D8, 0x241B18)
    static let towerSide = pair(0xEFDCCB, 0x2C211D)
    static let window = pair(0xFBF1E7, 0x5B4230)
    static let shadow = pair(0x784628, 0x000000)

    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func ui(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
}

/// The pictures were lit for a bright page; at night they step back.
private struct NightDimming: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.colorMultiply(scheme == .dark ? Color(white: 0.82) : .white)
    }
}

private struct SoftShadow: View {
    let opacity: Double
    var body: some View {
        EllipticalGradient(colors: [StreetColor.shadow.opacity(opacity), StreetColor.shadow.opacity(0)],
                           center: .center, startRadiusFraction: 0.1, endRadiusFraction: 0.5)
    }
}

/// A band of ground between two lines, running the street's slope.
private struct Band: Shape {
    let from: CGFloat, to: CGFloat
    func path(in rect: CGRect) -> Path {
        let (l, r) = (-20 as CGFloat, Street.designWidth + 20)
        return Path { p in
            p.move(to: CGPoint(x: l, y: Street.y(Street.buildingLine + from, at: l)))
            p.addLine(to: CGPoint(x: r, y: Street.y(Street.buildingLine + from, at: r)))
            p.addLine(to: CGPoint(x: r, y: Street.y(Street.buildingLine + to, at: r)))
            p.addLine(to: CGPoint(x: l, y: Street.y(Street.buildingLine + to, at: l)))
            p.closeSubpath()
        }
    }
}

/// The bands run along the ride, so sliding them would change nothing: they
/// stay still and only the joints and lane marks move.
private struct Ground: View {
    var body: some View {
        ZStack {
            Band(from: -110, to: -20).fill(StreetColor.pavement)
            Band(from: -14, to: Street.roadDepth).fill(StreetColor.road)
            Band(from: -20, to: -14).fill(StreetColor.kerb)
        }
    }
}

private struct Pavement: View {
    var body: some View {
        ZStack {
            Path { p in
                for x in stride(from: -80 as CGFloat, through: 1120, by: 56) {
                    let y = Street.y(Street.buildingLine - 80, at: x)
                    p.move(to: CGPoint(x: x, y: y))
                    p.addLine(to: CGPoint(x: x - 34, y: y + 52))
                }
            }
            .stroke(StreetColor.joint, lineWidth: 1.5)
            Path { p in
                for x in stride(from: -80 as CGFloat, through: 1120, by: 88) {
                    let y = Street.y(Street.buildingLine + 118, at: x)
                    p.addLines([CGPoint(x: x, y: y), CGPoint(x: x + 44, y: y + 11),
                                CGPoint(x: x + 44, y: y + 17), CGPoint(x: x, y: y + 6)])
                    p.closeSubpath()
                }
            }
            .fill(StreetColor.dash)
        }
    }
}

private struct Skyline: View {
    private struct Tower {
        let index: Int
        var x: CGFloat { CGFloat(index * 104 - 60) }
        var width: CGFloat { CGFloat(78 + index * 37 % 40) }
        var height: CGFloat { CGFloat(150 + index * 71 % 120) }
        var base: CGFloat { Street.y(300, at: x) }

        var front: Path {
            let right: CGFloat = x + width
            let drop: CGFloat = width * Street.slope
            return polygon([CGPoint(x: x, y: base), CGPoint(x: x, y: base - height),
                            CGPoint(x: right, y: base - height + drop), CGPoint(x: right, y: base + drop)])
        }

        var side: Path {
            let left: CGFloat = x + width
            let foot: CGFloat = base + width * Street.slope
            return polygon([CGPoint(x: left, y: foot), CGPoint(x: left, y: foot - height),
                            CGPoint(x: left + 26, y: foot - height - 13), CGPoint(x: left + 26, y: foot - 13)])
        }

        var windows: Path {
            var path = Path()
            for row in 0..<5 {
                for column in 0..<3 where (index * 7 + row * 5 + column * 3) % 5 != 0 {
                    let inset: CGFloat = 12 + CGFloat(column) * (width - 20) / 3
                    let left: CGFloat = x + inset
                    let top: CGFloat = base - height + 20 + CGFloat(row * 34) + inset * Street.slope
                    path.addPath(polygon([CGPoint(x: left, y: top), CGPoint(x: left + 11, y: top + 2.8),
                                          CGPoint(x: left + 11, y: top + 17.8), CGPoint(x: left, y: top + 15)]))
                }
            }
            return path
        }

        private func polygon(_ points: [CGPoint]) -> Path {
            var path = Path()
            path.addLines(points)
            path.closeSubpath()
            return path
        }
    }

    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                let tower = Tower(index: i)
                tower.front.fill(StreetColor.tower)
                tower.side.fill(StreetColor.towerSide)
                tower.windows.fill(StreetColor.window)
            }
        }
    }
}

/// A clay tree in the illustrations' style: three lit spheres on a trunk.
private struct Tree: View {
    private static let leaves = [Color(red: 0.725, green: 0.812, blue: 0.651),
                                 Color(red: 0.529, green: 0.651, blue: 0.482),
                                 Color(red: 0.357, green: 0.478, blue: 0.345)]

    var body: some View {
        ZStack(alignment: .topLeading) {
            SoftShadow(opacity: 0.4).frame(width: 50, height: 16).offset(x: 20, y: 114)
            UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3)
                .fill(LinearGradient(colors: [Color(red: 0.725, green: 0.541, blue: 0.388),
                                              Color(red: 0.478, green: 0.322, blue: 0.22)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: 8, height: 54)
                .offset(x: 41, y: 69)
            sphere(30, 62, 22)
            sphere(61, 60, 21)
            sphere(45, 38, 27)
        }
        .frame(width: 90, height: 130, alignment: .topLeading)
    }

    private func sphere(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: Self.leaves, center: UnitPoint(x: 0.35, y: 0.28),
                                 startRadius: 0, endRadius: r * 1.6))
            .frame(width: r * 2, height: r * 2)
            .offset(x: x - r, y: y - r)
    }
}

private struct DoorPin: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Path { p in
                p.move(to: CGPoint(x: w / 2, y: h))
                p.addCurve(to: CGPoint(x: 0, y: w / 2), control1: CGPoint(x: w * 0.33, y: h * 0.76),
                           control2: CGPoint(x: 0, y: h * 0.62))
                p.addArc(center: CGPoint(x: w / 2, y: w / 2), radius: w / 2,
                         startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                p.addCurve(to: CGPoint(x: w / 2, y: h), control1: CGPoint(x: w, y: h * 0.62),
                           control2: CGPoint(x: w * 0.67, y: h * 0.76))
            }
            .fill(RadialGradient(colors: [Color(red: 0.961, green: 0.604, blue: 0.486),
                                          Color(red: 0.886, green: 0.412, blue: 0.29),
                                          Color(red: 0.722, green: 0.278, blue: 0.173)],
                                 center: UnitPoint(x: 0.35, y: 0.2), startRadius: 0, endRadius: h * 0.8))
            Circle()
                .fill(Color(red: 1, green: 0.965, blue: 0.933))
                .frame(width: 22, height: 22)
                .position(x: w / 2, y: w / 2)
        }
    }
}

/// Three arrows that run ahead of the front wheel while the scooter moves.
private struct Chevrons: View {
    let started: Bool

    var body: some View {
        ForEach(0..<3, id: \.self) { i in
            let x = Street.wheelX + 98 + CGFloat(i) * 20
            let y = Street.y(Street.wheelLine, at: x) - 17
            Path { p in
                p.addLines([CGPoint(x: x, y: y - 7), CGPoint(x: x + 9, y: y + 2.5), CGPoint(x: x - 3, y: y + 7.5)])
            }
            .stroke(Color(red: 0.886, green: 0.412, blue: 0.29),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            .keyframeAnimator(initialValue: 0.0, trigger: started) { view, opacity in
                view.opacity(opacity)
            } keyframes: { _ in
                LinearKeyframe(0, duration: CourierSplash.rideStart + 0.1 + Double(i) * 0.08)
                LinearKeyframe(1, duration: 0.12)
                LinearKeyframe(0.25, duration: 0.24)
                LinearKeyframe(1, duration: 0.14)
                LinearKeyframe(0.25, duration: 0.24)
                LinearKeyframe(0.9, duration: 0.12)
                LinearKeyframe(0, duration: 0.15)
            }
        }
    }
}
