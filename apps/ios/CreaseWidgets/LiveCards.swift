import ActivityKit
import AppIntents
import SwiftUI

/// The three live notifications (owner, 2026-12-26, from six animated
/// designs): black, one graphic that carries the news, very few words.
///
///   pickup    a line filling from the car to the bag to the shop
///   ready     three skies, each a delivery time to tap
///   delivery  a car passing brownstones that light up, then your door opens
///
/// iOS does not run animations on a Lock Screen; it plays one, two seconds at
/// most, each time the card is updated. So everything here is drawn from the
/// state alone and glides from the old state to the new.
enum LiveStyle {
    static let coral = Color(red: 0.94, green: 0.54, blue: 0.40)
    static let coralDim = Color(red: 0.29, green: 0.14, blue: 0.09)
    static let gold = Color(red: 1.0, green: 0.81, blue: 0.48)
    static let quiet = Color.white.opacity(0.68)
    static let glide = Animation.smooth(duration: 1.6)

    static func accent(_ leg: OrderActivityAttributes.ContentState.Leg) -> Color {
        switch leg {
        case .pickup: coral
        case .ready: .white
        case .delivery: gold
        }
    }
}

struct LiveCard: View {
    let attributes: OrderActivityAttributes
    let state: OrderActivityAttributes.ContentState
    /// The offers have run out (ActivityContent.staleDate).
    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(state.title)
                    .font(.headline)
                    .foregroundStyle(LiveStyle.accent(state.leg))
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                Text(attributes.shortCode)
                    .font(.footnote.weight(.semibold).monospaced())
                    .foregroundStyle(LiveStyle.quiet)
                    .fixedSize()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            graphic

            if state.leg != .ready || isStale {
                Text(isStale && state.leg == .ready ? "Tap to choose a time" : state.detail)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        // A card is 160 pt at most and is clipped past it.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .modifier(ReadAsOne(on: state.leg != .ready || state.finished || isStale))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var graphic: some View {
        switch state.leg {
        case .pickup:
            PickupLine(stage: state.stage).padding(.vertical, 13)
        case .ready:
            if !isStale {
                SlotRow(orderId: attributes.orderId, slots: state.slots, booked: state.booked)
                    .padding(.top, 10)
            } else {
                Color.clear.frame(height: 10)
            }
        case .delivery:
            StreetScene(stage: state.stage, delivered: state.finished)
                .padding(.top, 6)
                .padding(.bottom, 8)
        }
    }
}

/// VoiceOver hears the card as one sentence, except where there are buttons.
private struct ReadAsOne: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.accessibilityElement(children: .combine) } else { content }
    }
}

// MARK: - Pickup

struct PickupLine: View {
    let stage: Double
    private static let nodes: [(at: Double, symbol: String)] = [(0, "car.fill"), (0.5, "bag.fill"), (1, "storefront.fill")]
    private static let node: CGFloat = 34

    var body: some View {
        GeometryReader { g in
            let run = g.size.width - Self.node
            ZStack(alignment: .leading) {
                Capsule().fill(LiveStyle.coralDim).frame(height: 14)
                Capsule().fill(LiveStyle.coral)
                    .frame(width: Self.node + run * stage, height: 14)
                ForEach(Self.nodes, id: \.at) { n in
                    let lit = stage >= n.at
                    Image(systemName: n.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(lit ? Color.white : LiveStyle.coral)
                        .frame(width: Self.node, height: Self.node)
                        .background(Circle().fill(lit ? LiveStyle.coral : LiveStyle.coralDim))
                        .offset(x: run * n.at)
                }
            }
            .frame(maxHeight: .infinity)
            .animation(LiveStyle.glide, value: stage)
        }
        .frame(height: Self.node)
        .accessibilityHidden(true)
    }
}

// MARK: - Clothes ready

struct SlotRow: View {
    let orderId: UUID
    let slots: [DeliverySlot]
    let booked: Bool
    var height: CGFloat = 42

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            ForEach(slots, id: \.start) { slot in
                if booked {
                    cell(slot)
                } else {
                    Button(intent: BookDeliveryIntent(orderId: orderId, slot: slot)) { cell(slot) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Deliver \(slot.day), \(slot.hours)")
                }
            }
        }
        .animation(LiveStyle.glide, value: slots)
    }

    private func cell(_ slot: DeliverySlot) -> some View {
        VStack(spacing: 2) {
            Sky(kind: slot.sky, booked: booked).frame(height: height)
                .padding(.bottom, 3)
            Text(slot.day).font(.footnote.weight(.semibold)).foregroundStyle(.white)
            Text(slot.hours).font(.caption).foregroundStyle(LiveStyle.quiet)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

struct Sky: View {
    let kind: String
    let booked: Bool

    private var colors: [Color] {
        switch kind {
        case "morning": [Color(red: 0.35, green: 0.66, blue: 1), Color(red: 0.66, green: 0.80, blue: 1), Color(red: 1, green: 0.85, blue: 0.54)]
        case "afternoon": [Color(red: 1, green: 0.77, blue: 0.42), Color(red: 1, green: 0.50, blue: 0.37), Color(red: 0.71, green: 0.28, blue: 0.50)]
        default: [Color(red: 1, green: 0.54, blue: 0.36), Color(red: 0.36, green: 0.25, blue: 0.66), Color(red: 0.11, green: 0.12, blue: 0.37)]
        }
    }

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
            .overlay(alignment: .leading) {
                Group {
                    if kind == "evening" {
                        Image(systemName: "moon.stars.fill").font(.system(size: 17)).foregroundStyle(.white)
                    } else {
                        Circle().fill(.white).frame(width: 20, height: 20)
                            .background(Circle().fill(.white.opacity(0.25)).frame(width: 32, height: 32))
                    }
                }
                .padding(.leading, 15)
            }
            .overlay(alignment: .trailing) {
                if booked {
                    Image(systemName: "checkmark").font(.system(size: 18, weight: .bold))
                        .foregroundStyle(kind == "morning" ? Color(red: 0.09, green: 0.23, blue: 0.40) : .white)
                        .padding(.trailing, 18)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Delivery

/// Six brownstones and yours, drawn on a 320 x 78 stage and scaled to fit.
struct StreetScene: View {
    let stage: Double
    let delivered: Bool

    private static let size = CGSize(width: 320, height: 78)
    private static let houses: [(x: CGFloat, w: CGFloat, h: CGFloat, dark: Int)] = [
        (0, 40, 46, 0), (43, 37, 54, 3), (83, 43, 43, 9), (129, 38, 58, 3), (170, 42, 49, 1), (215, 36, 52, 2),
    ]
    private static let brick = Color(red: 0.31, green: 0.19, blue: 0.14)
    private static let brickOff = Color(red: 0.19, green: 0.13, blue: 0.10)
    private static let window = Color(red: 0.93, green: 0.62, blue: 0.37)
    private static let windowOff = Color(red: 0.09, green: 0.06, blue: 0.04)

    /// The street starts once the driver has the clothes, half way along.
    private var carX: CGFloat { 238 * max(0.02, min(1, (stage - 0.5) / 0.45)) }

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width / Self.size.width, g.size.height / Self.size.height)
            scene
                .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
                .scaleEffect(k, anchor: .topLeading)
                .offset(x: (g.size.width - Self.size.width * k) / 2)
        }
        .frame(height: Self.size.height)
        .animation(LiveStyle.glide, value: stage)
        .animation(LiveStyle.glide, value: delivered)
        .accessibilityHidden(true)
    }

    private var scene: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.houses, id: \.x) { h in house(h, lit: carX > h.x + h.w / 2 - 8) }
            home
            Capsule().fill(.white.opacity(0.22)).frame(width: 320, height: 2.5).offset(y: 75)
            Image(systemName: "car.side.fill")
                .font(.system(size: 17))
                .foregroundStyle(.white)
                .shadow(color: .black, radius: 2)
                .offset(x: carX, y: 61)
        }
    }

    private func house(_ h: (x: CGFloat, w: CGFloat, h: CGFloat, dark: Int), lit: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 2.5).fill(lit ? Self.brick : Self.brickOff)
            RoundedRectangle(cornerRadius: 1.5).fill(lit ? Self.brick : Self.brickOff).brightness(0.08)
                .frame(width: h.w + 2, height: 4).offset(x: -1, y: -2)
            // Bit n of `dark`: nobody is home behind that window.
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.2)
                    .fill(lit && h.dark & (1 << i) == 0 ? Self.window : Self.windowOff)
                    .frame(width: 6.5, height: 9)
                    .offset(x: i % 2 == 0 ? 7 : h.w - 13.5, y: i < 2 ? 7 : 22)
            }
        }
        .frame(width: h.w, height: h.h)
        .offset(x: h.x, y: 72 - h.h)
    }

    private var home: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3)
                .fill(delivered ? Color(red: 0.77, green: 0.40, blue: 0.25) : Color(red: 0.42, green: 0.24, blue: 0.17))
                .frame(width: 58, height: 62)
            RoundedRectangle(cornerRadius: 2)
                .fill(delivered ? WidgetStyle.accentOnDark : Color(red: 0.52, green: 0.31, blue: 0.22))
                .frame(width: 62, height: 5).offset(x: -2, y: -3)
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5).fill(delivered ? LiveStyle.gold : Self.windowOff)
                    .frame(width: 10, height: 12).offset(x: 8 + CGFloat(i) * 16, y: 9)
            }
            RoundedRectangle(cornerRadius: 1.5).fill(delivered ? LiveStyle.gold : Self.windowOff)
                .frame(width: 11, height: 14).offset(x: 8, y: 30)
            // The doorway, the bag in it, and the door swinging back.
            Rectangle().fill(Color(red: 1, green: 0.95, blue: 0.84)).frame(width: 20, height: 31).offset(x: 30, y: 31)
            Image(systemName: "bag.fill").font(.system(size: 11)).foregroundStyle(WidgetStyle.accentOnDark)
                .offset(x: 37, y: 47)
            Rectangle().fill(Color(red: 0.33, green: 0.16, blue: 0.10)).frame(width: delivered ? 4 : 20, height: 31).offset(x: 30, y: 31)
        }
        .frame(width: 58, height: 62, alignment: .topLeading)
        .background {
            RadialGradient(colors: [LiveStyle.gold.opacity(0.5), .clear], center: .center, startRadius: 4, endRadius: 52)
                .frame(width: 116, height: 104)
                .opacity(delivered ? 1 : 0)
        }
        .offset(x: 260, y: 11)
    }
}
