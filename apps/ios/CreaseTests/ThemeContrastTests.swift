import SwiftUI
import Testing
import UIKit
@testable import Crease

/// The Espresso palette (owner, 2026-11-23). Apple's accessibility audit only
/// looks at the screens the UI tests reach; this checks every text-on-surface
/// pair the palette is built from, in both modes, against WCAG's ratios.
struct ThemeContrastTests {
    private func luminance(_ color: Color, _ style: UIUserInterfaceStyle) -> Double {
        let c = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ v: CGFloat) -> Double {
            let v = Double(v)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private func ratio(_ a: Color, _ b: Color, _ style: UIUserInterfaceStyle) -> Double {
        let (x, y) = (luminance(a, style), luminance(b, style))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func bodyTextIsHighContrastOnEveryBackground(_ style: UIUserInterfaceStyle) {
        for bg in [Theme.canvas, Theme.surface, Theme.raised] {
            #expect(ratio(Theme.ink, bg, style) >= 7)
            #expect(ratio(Theme.muted, bg, style) >= 4.5)
        }
    }

    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func terracottaTextPassesOnPageAndCards(_ style: UIUserInterfaceStyle) {
        for bg in [Theme.canvas, Theme.surface, Theme.raised] {
            #expect(ratio(Theme.accent, bg, style) >= 4.5)
        }
    }

    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func buttonLabelsReadOnTheEspressoFill(_ style: UIUserInterfaceStyle) {
        #expect(ratio(Theme.onInk, Theme.accentFill, style) >= 7)
    }

    @Test func darkModeSharesTheSplashCanvas() throws {
        let splash = try #require(UIColor(named: "SplashBackground"))
            .resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        let canvas = UIColor(Theme.canvas).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        func rgb(_ c: UIColor) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b]
        }
        for (x, y) in zip(rgb(splash), rgb(canvas)) { #expect(abs(x - y) < 0.003) }
    }

    /// The order ticket's cream type on its terracotta, at both ends of the
    /// gradient, the dimmed type blended over the card the way it renders.
    @Test func ticketTypePassesAcrossItsGradient() {
        func blended(_ fg: Color, _ alpha: Double, over bg: Color) -> Color {
            let f = UIColor(fg), b = UIColor(bg)
            var fr: CGFloat = 0, fgc: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
            var br: CGFloat = 0, bgc: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
            f.getRed(&fr, green: &fgc, blue: &fb, alpha: &fa)
            b.getRed(&br, green: &bgc, blue: &bb, alpha: &ba)
            let a = CGFloat(alpha)
            return Color(red: fr * a + br * (1 - a), green: fgc * a + bgc * (1 - a), blue: fb * a + bb * (1 - a))
        }
        for bg in [Theme.TicketColor.top, Theme.TicketColor.bottom] {
            #expect(ratio(Theme.TicketColor.cream, bg, .light) >= 4.5)
            #expect(ratio(blended(Theme.TicketColor.cream, Theme.TicketColor.dimOpacity, over: bg), bg, .light) >= 4.5)
        }
    }
}
