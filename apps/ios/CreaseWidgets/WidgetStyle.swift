import SwiftUI
import UIKit

/// The app's Espresso palette (Crease/Core/Theme.swift), for the extension,
/// which cannot link the app.
enum WidgetStyle {
    static let ink = hex(light: 0x2B1D18, dark: 0xFFF6EE)
    static let accent = hex(light: 0xA84E32, dark: 0xE0805F)
    static let muted = hex(light: 0x5E524C, dark: 0xBFB3AC)
    static let track = hex(light: 0xE8E2DC, dark: 0x3A302B)
    static let canvas = hex(light: 0xFFFFFF, dark: 0x1A1412)
    /// The Live Activity and Dynamic Island draw on black or a dark material;
    /// the dark half of the palette reads there in both appearances.
    static let accentOnDark = Color(red: 0xE0 / 255, green: 0x80 / 255, blue: 0x5F / 255)

    static func hex(light: UInt32, dark: UInt32) -> Color {
        func ui(_ h: UInt32) -> UIColor {
            UIColor(red: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255,
                    blue: CGFloat(h & 0xff) / 255, alpha: 1)
        }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
}

/// The journey track as on the order card: one segment per step, lit up to
/// the step the order is on.
struct StepTrack: View {
    let step: Int?
    let count: Int
    var lit: Color = WidgetStyle.accent
    var unlit: Color = WidgetStyle.track
    var height: CGFloat = 5

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(count, 1), id: \.self) { i in
                Capsule()
                    .fill(i <= (step ?? -1) ? lit : unlit)
                    .frame(height: height)
            }
        }
        .accessibilityHidden(true)
    }
}
