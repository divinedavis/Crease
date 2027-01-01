import SwiftUI
import UIKit

/// Launch splash: the word comes first, becomes the Pleat mark, and the mark
/// becomes the header (owner, 2026-11-29: "start with crease then turn it
/// into the logo and put the logo in the header", reversing the 11/23 order).
///
/// On the brand's cream "crease" rises into view, holds a beat, then steps up
/// and away while the pleat draws itself in one stroke in its place and the
/// pressed line slides out under it. When the app knows where it is going,
/// the whole cream screen shrinks up into a strip at the top, carrying the
/// mark with it, and the mark lands exactly on the Home bar's own logo
/// (`PleatMark`) before the strip melts into the page. Where that logo is
/// comes from `SplashTarget`, which the real one reports; with no target (the
/// sign-in screen, whose title is still the word) the splash lifts away.
///
/// The exit is the "we're ready" signal, not a timer: `ready` is the auth
/// gate having resolved. The intro always finishes first, so a fast launch
/// never cuts the drawing off; a slow keychain read keeps the word up rather
/// than lifting it to reveal a spinner.
///
/// The cream matches the launch screen (the `SplashBackground` colour, which
/// Info.plist's UILaunchScreen also names), so the hand-off from the static
/// launch image is invisible. Reduce Motion gets the finished mark and a
/// plain crossfade.
///
/// The day's first launch plays the courier scene above the word first
/// (`CourierSplash`); the ending is the same. A tap, or arriving from a
/// notification or a link (`hurry`), cuts that scene short.
struct SplashView: View {
    /// True once the screen behind this one is the real one.
    let ready: Bool
    /// Play the courier scene before the mark. Never with Reduce Motion.
    var courier = false
    /// The customer came for something in particular: skip the scene.
    var hurry = false
    /// Fired as soon as `ready`: the screen underneath fades and rises into
    /// place while the opaque cream still hides it, so its logo has settled
    /// by the time the splash mark flies onto it. (Measured on launch: the
    /// Home bar's title moves 26 pt as it settles.)
    let onPrepare: () -> Void
    /// Fired as the overlay starts lifting: the screen underneath takes
    /// touches and VoiceOver from here.
    let onReveal: () -> Void
    /// Fired once, after the last frame, so the owner can drop the overlay.
    let onFinished: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Timings from the approved mock-ups (seconds from first frame).
    private static let wordStart: TimeInterval = 0.1
    private static let wordLength: TimeInterval = 0.45
    private static let wordOutStart: TimeInterval = 0.85
    private static let wordOutLength: TimeInterval = 0.3
    private static let drawStart: TimeInterval = 0.95
    private static let drawLength: TimeInterval = 0.65
    private static let pressStart: TimeInterval = 1.5
    private static let pressLength: TimeInterval = 0.3
    /// The finished mark stays up a beat before it can move.
    static let introLength: TimeInterval = 1.95
    /// The splash mark's square, on the icon's 100-point canvas.
    static let markSize: CGFloat = 150
    /// Reduce Motion skips the drawing, so only a short hold.
    private static let stillHold: TimeInterval = 0.7
    /// The flight up into the header, with the cream shrinking behind it.
    static let flightLength: TimeInterval = 0.75
    /// Then the cream strip melts away and the real logo takes over.
    private static let meltLength: TimeInterval = 0.35
    private static let liftLength: TimeInterval = 0.45
    /// How long the screen underneath gets to settle after `onPrepare`
    /// (its rise is 0.4 s) before the mark flies to where it is.
    static let settleTime: TimeInterval = 0.5
    /// How long to wait, beyond that, for the screen to say where its logo
    /// is before lifting away without it.
    private static let targetWait: TimeInterval = 0.6

    /// The pleat's brand colour (the app icon's terracotta), on cream and on
    /// the dark launch colour alike.
    static let markColor = Color(red: 0.722, green: 0.341, blue: 0.227)
    /// Deep brown on cream; cream on the dark launch colour.
    static let wordColor = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.965, blue: 0.933, alpha: 1)
            : UIColor(red: 0.494, green: 0.212, blue: 0.133, alpha: 1)
    })

    @State private var heldLongEnough = false
    /// `ready` as last seen. The `.task` closure below captures the view value
    /// it was created with, so reading `ready` from inside it after the hold
    /// gives the value at launch, false, and the exit never plays. State is
    /// read through storage, so it is current.
    @State private var isReady = false
    @State private var preparedAt: Date?
    @State private var exiting = false
    @State private var drawn: CGFloat = 0
    @State private var pressed: CGFloat = 0
    @State private var wordShown = false
    @State private var wordGone = false
    /// Where the mark sits at rest, measured, so the flight knows its start.
    @State private var markFrame: CGRect = .zero
    @State private var flightOffset: CGSize = .zero
    @State private var flightScale: CGFloat = 1
    @State private var landed = false
    @State private var markOpacity = 1.0
    /// Nil while the cream fills the screen; the strip's height once it
    /// shrinks up behind the header.
    @State private var stripBottom: CGFloat?
    @State private var lifted = false
    @State private var coverOpacity = 1.0
    @State private var overallOpacity = 1.0
    /// The courier scene was cut short; the finished mark stands in for it.
    @State private var skipped = false

    private var playsCourier: Bool { courier && !reduceMotion }

    var body: some View {
        ZStack {
            // A reader that itself ignores the safe area reports the whole
            // screen, which is what the strip shrinks from.
            GeometryReader { g in
                Color("SplashBackground")
                    .frame(height: stripBottom ?? g.size.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .ignoresSafeArea()
            .opacity(coverOpacity)

            if playsCourier {
                GeometryReader { g in
                    CourierScene()
                        .scaleEffect(Street.scale(for: g.size.width), anchor: .topLeading)
                }
                .ignoresSafeArea()
                .opacity(skipped ? 0 : 1)
            }

            GeometryReader { g in
                ZStack {
                    if playsCourier {
                        CourierWord()
                            .opacity(wordGone ? 0 : 1)
                            .offset(y: wordGone ? -14 : 0)
                            .opacity(skipped ? 0 : 1)
                    } else {
                        Text("crease")
                            .font(Font(WordmarkFont.uiFont(size: 46)))
                            .foregroundStyle(Self.wordColor)
                            // One modifier per step. Both steps' end states are
                            // set at launch (the animations carry the delays),
                            // so a single combined `wordShown && !wordGone`
                            // never changes and the word never shows.
                            .opacity(wordShown ? 1 : 0)
                            .offset(y: wordShown ? 0 : 12)
                            .opacity(wordGone ? 0 : 1)
                            .offset(y: wordGone ? -14 : 0)
                    }

                    mark
                }
                .position(x: g.size.width / 2,
                          y: playsCourier ? Street.markCentre * Street.scale(for: g.size.width) : g.size.height / 2)
            }
            .ignoresSafeArea()
            .offset(y: lifted ? -40 : 0)
            .scaleEffect(lifted ? 1.15 : 1)
            .opacity(lifted ? 0 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Crease")
            .accessibilityIdentifier("splash.wordmark")
        }
        .ignoresSafeArea()
        .opacity(overallOpacity)
        .contentShape(Rectangle())
        .onTapGesture(perform: skip)
        // Once lifting, taps fall through to the screen rising underneath
        // instead of landing on a fading cover. Last, so it covers the tap
        // gesture too: outside it, that gesture ate the first tap on Home.
        .allowsHitTesting(!exiting)
        .task {
            playIntro()
            try? await Task.sleep(for: .seconds(holdLength))
            heldLongEnough = true
            exitIfDue()
        }
        .onAppear {
            isReady = ready
            exitIfDue()
            if hurry { skip() }
        }
        .onChange(of: hurry) { _, now in if now { skip() } }
        .onChange(of: ready) { _, now in
            isReady = now
            exitIfDue()
        }
    }

    private var mark: some View {
        ZStack {
            // Every step's end state is set at launch, so a skip cannot hurry
            // the drawing along; a finished mark fades in over it instead.
            if skipped {
                PleatMark(color: landed ? Theme.accent : Self.markColor)
                    .transition(.opacity)
            } else {
                PleatMark(drawn: drawn, pressed: pressed, color: landed ? Theme.accent : Self.markColor)
            }
        }
        .frame(width: Self.markSize, height: Self.markSize)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { markFrame = $0 }
        .opacity(markOpacity)
        .scaleEffect(flightScale)
        .offset(flightOffset)
    }

    private var holdLength: TimeInterval {
        if reduceMotion { return Self.stillHold }
        return courier ? CourierSplash.introLength : Self.introLength
    }

    /// Cuts the courier scene short. The short splash is already over in two
    /// seconds, so there it does nothing.
    private func skip() {
        guard playsCourier, !skipped, !heldLongEnough else { return }
        withAnimation(.easeOut(duration: CourierSplash.skipLength)) { skipped = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(CourierSplash.skipLength + 0.1))
            heldLongEnough = true
            exitIfDue()
        }
    }

    private func playIntro() {
        if reduceMotion {
            drawn = 1; pressed = 1; wordShown = true; wordGone = true
            return
        }
        let wordOut = courier ? CourierSplash.wordOutStart : Self.wordOutStart
        let draw = courier ? CourierSplash.drawStart : Self.drawStart
        let press = courier ? CourierSplash.pressStart : Self.pressStart
        withAnimation(.easeOut(duration: Self.wordLength).delay(Self.wordStart)) { wordShown = true }
        withAnimation(.easeIn(duration: Self.wordOutLength).delay(wordOut)) { wordGone = true }
        withAnimation(.timingCurve(0.6, 0, 0.2, 1, duration: Self.drawLength).delay(draw)) { drawn = 1 }
        withAnimation(.easeOut(duration: Self.pressLength).delay(press)) { pressed = 1 }
    }

    private func exitIfDue() {
        if isReady, preparedAt == nil {
            preparedAt = .now
            onPrepare()
        }
        guard isReady, heldLongEnough, !exiting else { return }
        exiting = true
        if reduceMotion {
            onReveal()
            // A plain crossfade: nothing moves.
            withAnimation(.easeOut(duration: Self.liftLength)) { overallOpacity = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.liftLength, execute: onFinished)
            return
        }
        Task { @MainActor in
            // Let the screen underneath finish rising into place, then wait
            // for it to report its logo if it has not yet.
            let settling = Self.settleTime - Date.now.timeIntervalSince(preparedAt ?? .now)
            if settling > 0 { try? await Task.sleep(for: .seconds(settling)) }
            var waited: TimeInterval = 0
            while SplashTarget.shared.frame == nil, waited < Self.targetWait {
                try? await Task.sleep(for: .milliseconds(50))
                waited += 0.05
            }
            if let target = SplashTarget.shared.frame, let flight = Self.flight(from: markFrame, to: target) {
                fly(flight)
            } else {
                liftAway()
            }
        }
    }

    /// Where the mark goes: its centre onto the target's, scaled to its
    /// width. Both are the mark's full square, so the drawn pleat lands on
    /// the drawn pleat. The target has already settled (see `onPrepare`).
    /// The strip stops just under the visible pleat, not the square (whose
    /// lower quarter is empty canvas).
    static func flight(from mark: CGRect, to target: CGRect) -> (offset: CGSize, scale: CGFloat, stripBottom: CGFloat)? {
        guard mark.width > 0, target.width > 0 else { return nil }
        return (
            CGSize(width: target.midX - mark.midX, height: target.midY - mark.midY),
            target.width / mark.width,
            target.minY + target.height * PleatMark.inkBottom + 14
        )
    }

    private func fly(_ flight: (offset: CGSize, scale: CGFloat, stripBottom: CGFloat)) {
        onReveal()
        withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: Self.flightLength)) {
            flightOffset = flight.offset
            flightScale = flight.scale
            stripBottom = flight.stripBottom
            landed = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.flightLength) {
            withAnimation(.easeIn(duration: Self.meltLength)) { coverOpacity = 0 }
            withAnimation(.linear(duration: 0.25).delay(Self.meltLength * 0.6)) { markOpacity = 0 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.flightLength + Self.meltLength + 0.1, execute: onFinished)
    }

    private func liftAway() {
        onReveal()
        withAnimation(.easeIn(duration: Self.liftLength)) {
            coverOpacity = 0
            lifted = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.liftLength, execute: onFinished)
    }
}

/// "crease" rising letter by letter as the scooter pulls away, and the line
/// under it. Fixed sizes: it is a logo, and it has to fit under the street.
private struct CourierWord: View {
    @State private var risen = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array("crease".enumerated()), id: \.offset) { i, letter in
                Text(String(letter))
                    .offset(y: risen ? 0 : 80)
                    .animation(.easeOut(duration: 0.45).delay(CourierSplash.wordStart + Double(i) * 0.055), value: risen)
            }
        }
        .font(Font(WordmarkFont.uiFont(size: 58)))
        .foregroundStyle(SplashView.wordColor)
        // Room for the italic's overhang, which the clip would shave off.
        .padding(.horizontal, 12)
        .frame(height: 80)
        .clipped()
        .overlay(alignment: .bottom) {
            Text("Picked up, cleaned, back at your door.")
                .font(.custom("PlusJakartaSans-Medium", fixedSize: 15))
                .foregroundStyle(SplashView.wordColor.opacity(0.75))
                .fixedSize()
                .offset(y: 24)
                .opacity(risen ? 1 : 0)
                .animation(.easeOut(duration: 0.35).delay(CourierSplash.wordStart + 0.5), value: risen)
        }
        .onAppear { risen = true }
    }
}

/// Where the screen's own Pleat logo is, so the splash mark can land on it.
/// The Home bar's logo reports itself; with none on screen (sign-in) there is
/// no target and the splash lifts away.
@MainActor @Observable
final class SplashTarget {
    static let shared = SplashTarget()
    var frame: CGRect?
}

/// The Pleat mark's zigzag, on the icon's 100-point canvas.
struct PleatStroke: Shape {
    static let points: [CGPoint] = [
        CGPoint(x: 18, y: 62), CGPoint(x: 30, y: 38), CGPoint(x: 42, y: 62),
        CGPoint(x: 54, y: 38), CGPoint(x: 66, y: 62), CGPoint(x: 78, y: 38),
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (i, p) in Self.points.enumerated() {
            let point = CGPoint(x: rect.minX + p.x / 100 * rect.width, y: rect.minY + p.y / 100 * rect.height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// The Pleat mark: the zigzag and its pressed line, drawn in a square on the
/// icon's 100-point canvas. The splash animates `drawn` and `pressed`; the
/// Home bar shows it finished. Stroke widths follow the square, so a scaled
/// splash mark and the bar's smaller one look identical when they meet.
struct PleatMark: View {
    var drawn: CGFloat = 1
    var pressed: CGFloat = 1
    var color: Color = Theme.accent

    /// Where the ink ends, as a fraction of the square: the press line at
    /// 0.74 plus half its stroke.
    static let inkBottom: CGFloat = 0.755

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            ZStack {
                PleatStroke()
                    .trim(from: 0, to: drawn)
                    .stroke(color, style: StrokeStyle(lineWidth: side * 0.075, lineCap: .round, lineJoin: .round))
                PressLine()
                    .stroke(color, style: StrokeStyle(lineWidth: side * 0.03, lineCap: .round))
                    .scaleEffect(x: pressed, y: 1, anchor: .center)
                    .opacity(0.55)
            }
        }
    }
}

/// The Home bar's logo: the finished Pleat mark, which the splash mark lands
/// on. Its square is bigger than the bar, so it overflows a smaller frame
/// centred on the ink (the canvas's empty margins are not clipped, only
/// ignored for layout).
struct PleatLogo: View {
    /// The square the mark is drawn in; the pleat itself is 60% as wide.
    static let square: CGFloat = 56

    var body: some View {
        PleatMark()
            .frame(width: Self.square, height: Self.square)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                SplashTarget.shared.frame = frame
            }
            .onDisappear { SplashTarget.shared.frame = nil }
            // The ink spans x 18–78 and y 38–74 of the canvas: centre the
            // layout box on it rather than on the square.
            .offset(x: Self.square * 0.02, y: -Self.square * 0.06)
            .frame(width: Self.square * 0.64, height: Self.square * 0.44)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Crease")
            .accessibilityAddTraits([.isHeader, .isImage])
            .accessibilityIdentifier("home.logo")
    }
}

/// The pressed line under the pleat.
struct PressLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 0.2 * rect.width, y: rect.minY + 0.74 * rect.height))
        path.addLine(to: CGPoint(x: rect.minX + 0.8 * rect.width, y: rect.minY + 0.74 * rect.height))
        return path
    }
}

/// The rise-and-fade the screen underneath does while the splash lifts.
struct SplashRevealModifier: ViewModifier {
    /// How far below its place the screen waits before rising in.
    static let rise: CGFloat = 16
    let revealed: Bool
    /// Hidden from touch-driven tools until the splash lifts: the buttons
    /// exist from the first frame, and a tap aimed at one while the cream
    /// still covers it lands on the splash instead.
    let interactive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // Not there to VoiceOver or UI tests until the splash lifts: the
            // buttons exist from the first frame, and a tap aimed at one
            // while the mark is still drawing lands on the splash instead.
            .accessibilityHidden(!interactive)
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed || reduceMotion ? 0 : Self.rise)
            .animation(.easeOut(duration: 0.4), value: revealed)
    }
}
