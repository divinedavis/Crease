import CoreLocation
import SwiftUI

/// The booking sheet's controls (owner, 2026-12-31: "modernize this sheet and
/// show the sum and calculations behind the prices. Make it simple", then "I
/// like 3 and also give the user the ability to change the options in this
/// screen too").
///
/// One number, the math behind it a tap away, and three rows that open where
/// they are. Only one thing is ever open, so the sheet stays short and the
/// answer to a tap is always right under the row that was tapped.
enum BookingPanel: String, Equatable {
    case math, cleaner, laundry, delivery

    /// Tapping the open one closes it; tapping another swaps them.
    static func toggled(_ current: BookingPanel?, _ tapped: BookingPanel) -> BookingPanel? {
        current == tapped ? nil : tapped
    }
}

/// The words on the sheet, apart from the views so they can be tested.
enum BookingCopy {
    static func headline(kind: ServiceKind, option: ServiceOption, hasItems: Bool) -> String {
        guard option.carriesCleaning else { return option.name }
        let trip = option.name.lowercased()
        // Before anything is picked the number is the courier alone, and it
        // has to say so or it reads as the whole bill.
        return hasItems ? "\(kind.label), \(trip)" : "\(option.name), before cleaning"
    }

    /// When the money moves. A return carries no cleaning bill: it used to say
    /// one payment covered the cleaning, which it never did.
    static func footnote(kind: ServiceKind, option: ServiceOption) -> String {
        guard option.carriesCleaning else {
            return "This covers the ride home. Cleaning is paid to the shop."
        }
        return kind == .washFold
            ? "Held today. Charged after the shop weighs it."
            : "Held today. Charged after the shop counts it."
    }

    /// "10 lb", "3 items", or an invitation.
    static func bag(_ lines: [(item: ServiceItem, entered: Double)]) -> String {
        let pounds = lines.filter { $0.item.isByWeight }.reduce(0) { $0 + $1.entered }
        let pieces = lines.filter { !$0.item.isByWeight }.reduce(0) { $0 + Int($1.entered) }
        var parts: [String] = []
        if pounds > 0 { parts.append("\(ServicePricing.unitsLabel(pounds)) lb") }
        if pieces > 0 { parts.append(pieces == 1 ? "1 item" : "\(pieces) items") }
        return parts.isEmpty ? "Choose" : parts.joined(separator: ", ")
    }

    /// Short enough for one line beside the price at a large text size, so
    /// all three trips show at once. The driver's time is on the map.
    static func tripDetail(_ option: ServiceOption) -> String {
        switch option.id {
        case "return_only": "We bring it home"
        case "pickup_only": "You fetch it after"
        default: "There and back"
        }
    }
}

/// "Wash & fold, round trip / $49.95 / See the math".
struct BookingTotal: View {
    let headline: String
    let cents: Int
    let lines: [ServicePricing.MathLine]
    let open: Bool
    let onToggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 2) {
                Text(headline)
                    .font(.app(.subheadline))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                Text(cents.asMoney)
                    .font(.app(size: 52, relativeTo: .largeTitle).weight(.bold))
                    .tracking(-1)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(reduceMotion ? .identity : .numericText(value: Double(cents)))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(headline), \(cents.asMoney)")
            .accessibilityIdentifier("booking-total")

            Button(action: onToggle) {
                HStack(spacing: 8) {
                    Text(open ? "Hide the math" : "See the math")
                    Image(systemName: "chevron.down")
                        .font(.app(.caption).weight(.bold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .font(.app(.footnote).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Theme.surface, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("see-the-math")

            if open { math.transition(.opacity) }
        }
        .frame(maxWidth: .infinity)
    }

    private var math: some View {
        VStack(spacing: 0) {
            ForEach(lines) { line in
                row(line.label, line.cents, strong: false)
                Divider().overlay(Theme.line)
            }
            row("Total", cents, strong: true)
        }
        .padding(.horizontal, 16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func row(_ label: String, _ cents: Int, strong: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(strong ? Theme.ink : Theme.muted)
                .fontWeight(strong ? .semibold : .regular)
            Spacer(minLength: 8)
            Text(cents.asMoney).fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.ink)
        }
        .font(.app(.subheadline))
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

/// A row that opens in place: what it is, what is chosen, and a chevron.
struct BookingRow<Panel: View>: View {
    let title: String
    let value: String
    let spoken: String
    let id: String
    let open: Bool
    let onToggle: () -> Void
    @ViewBuilder var panel: () -> Panel

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: 12) {
                    // Side by side when it fits, one over the other when the
                    // text is too large for that: never broken mid-word.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Text(title).foregroundStyle(Theme.muted).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(value).fontWeight(.semibold).foregroundStyle(Theme.ink).lineLimit(1)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).foregroundStyle(Theme.muted)
                            Text(value).fontWeight(.semibold).foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                    }
                    Image(systemName: "chevron.down")
                        .font(.app(.footnote).weight(.semibold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .font(.app(.body))
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityHint("Shows the choices")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(id)

            if open {
                panel()
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
    }
}

/// One choice inside an open row: a name, a line about it, and a tick.
struct BookingChoice: View {
    let title: String
    let detail: String
    var price: String? = nil
    let selected: Bool
    let spoken: String
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.app(.title3))
                    .foregroundStyle(selected ? Theme.ink : Theme.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.app(.subheadline).weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail)
                        .font(.app(.caption))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if let price {
                    Text(price)
                        .font(.app(.subheadline).weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.ink)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.ink, lineWidth: selected ? 2 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
    }
}

/// The open Laundry row: which service, how much of it, and a way to the full
/// list with its photo and care-label tools.
struct LaundryPanel: View {
    let shopName: String
    let menu: [ServiceItem]
    @Binding var kind: ServiceKind
    @Binding var quantities: [UUID: Double]
    let onAllItems: () -> Void

    /// A per-piece price list can run to dozens of lines; the sheet shows what
    /// is in the bag and leaves the rest to the full list.
    private static let mostShown = 3

    private var items: [ServiceItem] { menu.filter { $0.serviceType == kind.rawValue } }

    private var shown: [ServiceItem] {
        guard items.count > Self.mostShown else { return items }
        return Array(items.filter { $0.isByWeight || (quantities[$0.id] ?? 0) > 0 }.prefix(Self.mostShown))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(ServiceKind.allCases) { service in
                    let on = service == kind
                    Button { withAnimation(Motion.snappy) { pick(service) } } label: {
                        Text(service.label)
                            .font(.app(.footnote).weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(on ? Theme.onInk : Theme.ink)
                            .padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? Theme.ink : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                    .accessibilityIdentifier("kind-\(service.rawValue)")
                }
            }
            .padding(4)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            if items.isEmpty {
                Text("\(shopName) doesn't offer \(kind.label.lowercased()) yet")
                    .font(.app(.subheadline))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            ForEach(shown) { counter($0) }

            Button(action: onAllItems) {
                HStack(spacing: 6) {
                    Text("All items and photo tools")
                    Image(systemName: "chevron.right").font(.app(.caption).weight(.bold)).accessibilityHidden(true)
                }
                .font(.app(.footnote).weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(menu.isEmpty)
            .accessibilityIdentifier("all-items")
        }
    }

    /// Looking at another service never empties the bag; the order is only
    /// ever the service on screen. One that is weighed opens at its floor.
    private func pick(_ service: ServiceKind) {
        kind = service
        if let line = ServicePricing.lineToOpenAtMinimum(menu: menu, serviceType: service.rawValue, entered: quantities) {
            quantities[line.id] = ServicePricing.openingUnits(line)
        }
    }

    private func counter(_ item: ServiceItem) -> some View {
        let entered = quantities[item.id] ?? 0
        let amount = item.isByWeight ? "\(ServicePricing.unitsLabel(entered)) lb" : "\(Int(entered))"
        // The sheet can't take a weighed bag under the shop's floor: the price
        // would not move, and the full list is where a line is removed.
        let atFloor = item.isByWeight && entered > 0 && entered <= ServicePricing.startingUnits(item)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.label)
                    .font(.app(.subheadline).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Text("\(item.unitPriceCents.asMoney) \(item.isByWeight ? "a pound" : "each")")
                    .font(.app(.caption))
                    .foregroundStyle(Theme.muted)
                if atFloor, item.minimumUnits > 0 {
                    Text("\(ServicePricing.unitsLabel(item.minimumUnits)) lb minimum")
                        .font(.app(.caption))
                        .foregroundStyle(Theme.muted)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            stepButton("minus", "Less \(item.label.lowercased())", enabled: entered > 0 && !atFloor) {
                quantities[item.id] = ServicePricing.steppedDown(item, from: entered)
            }
            Text(amount)
                .font(.app(.body).weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 48)
                .accessibilityIdentifier("amount-\(item.code)")
            stepButton("plus", "More \(item.label.lowercased())", enabled: entered < ServicePricing.ceiling(item)) {
                quantities[item.id] = ServicePricing.steppedUp(item, from: entered)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func stepButton(_ symbol: String, _ label: String, enabled: Bool, _ step: @escaping () -> Void) -> some View {
        Button { withAnimation(Motion.snappy) { step() } } label: {
            Image(systemName: symbol)
                .font(.app(size: 17).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .background(Theme.surfaceStrong, in: Circle())
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(PressableStyle())
        .buttonRepeatBehavior(.enabled)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}
