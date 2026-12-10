import SwiftUI
import UIKit

/// A finished order as a ticket: the order on the front, the receipt on the
/// back, flipped over in 3D by "View receipt" or a tap on the card (owner,
/// 2026-12-09, from a "flip the card to see the receipt" reference).
///
/// Only for orders with nothing left to track (`Order.showsTicket`); anything
/// still moving keeps the tracking screen in OrderDetailView.
struct OrderTicketView: View {
    let order: Order
    /// "Book this again". Nil when the order cannot be repeated (nothing
    /// itemised, or no shop or address on file), and then there is no button.
    var rebook: (() -> Void)?

    @State private var flipped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 18) {
            ticket
            buttons
        }
    }

    // MARK: - The card

    private var ticket: some View {
        EqualHeightStack {
            // Only the face that is up is in the accessibility tree, so
            // VoiceOver never reads the receipt through the order or back.
            front
                .accessibilityHidden(flipped)
                .modifier(TicketFlip(angle: flipped ? 180 : 0, isBack: false, flat: reduceMotion))
            back
                .accessibilityHidden(!flipped)
                .modifier(TicketFlip(angle: flipped ? 180 : 0, isBack: true, flat: reduceMotion))
        }
        .padding(.top, TicketShape.notch)
        .overlay(alignment: .top) { badge }
        .contentShape(Rectangle())
        .onTapGesture { flip() }
    }

    private var badge: some View {
        Image("AppIconArt")
            .resizable()
            .scaledToFill()
            .frame(width: 50, height: 50)
            .clipShape(Circle())
            .padding(4)
            .background(Theme.TicketColor.cream, in: Circle())
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            .accessibilityHidden(true)
    }

    private var front: some View {
        VStack(spacing: 0) {
            heading(order.cleaner?.name ?? "Crease")
            perforation
            VStack(spacing: 14) {
                ForEach((order.orderItems ?? []).prefix(3)) { item in
                    line(art: item.illustration,
                         title: item.label,
                         detail: "\(item.amountText) · \(item.unitPriceCents.asMoney) each",
                         cents: item.totalCents)
                }
                if let more = moreItemsText {
                    Text(more)
                        .font(.app(.caption))
                        .foregroundStyle(Theme.TicketColor.dim)
                }
                line(art: tierArt,
                     title: order.serviceTierName,
                     detail: "Delivery",
                     cents: order.deliveryFeeCents)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)

            if order.status == .delivered { trail }
            Spacer(minLength: 18)
            outcomeBand
        }
        .ticketFace()
    }

    private var back: some View {
        VStack(spacing: 0) {
            heading("Receipt")
            perforation
            VStack(spacing: 9) {
                ForEach(order.orderItems ?? []) { item in
                    receiptRow("\(item.label), \(item.amountText)", item.totalCents.asMoney)
                }
                receiptRow("Delivery, \(order.serviceTierName.lowercased())", order.deliveryFeeCents.asMoney)
                if order.otherFeesCents > 0 {
                    receiptRow("Taxes & other fees", order.otherFeesCents.asMoney)
                }
                if order.status == .cancelled {
                    Text("This order was cancelled. Any refund goes back to the card you paid with.")
                        .font(.app(.footnote))
                        .foregroundStyle(Theme.TicketColor.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                } else {
                    Rectangle().fill(Theme.TicketColor.rule).frame(height: 1).padding(.vertical, 4)
                    HStack {
                        Text("Total").font(.app(.headline))
                        Spacer()
                        Text(order.receiptTotalCents.asMoney)
                            .font(.app(.headline).monospacedDigit())
                            .accessibilityLabel(OrderDetailView.spoken(order.receiptTotalCents))
                    }
                    .foregroundStyle(Theme.TicketColor.cream)
                    .accessibilityElement(children: .combine)
                }
                if let drivers = driversText {
                    receiptRow("Drivers", drivers).padding(.top, 6)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            HStack(alignment: .top, spacing: 14) {
                if let address = order.address {
                    place(order.addressLabel,
                          [address.label, address.line1, "\(address.city), \(address.state) \(address.postalCode)"])
                }
                if let shop = order.cleaner {
                    place("Cleaned at", [shop.name, shop.line1, "\(shop.city), \(shop.state)"])
                }
            }
            .padding(.horizontal, 20)
            Spacer(minLength: 34)
        }
        .ticketFace()
    }

    // MARK: - Pieces

    private func heading(_ title: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.app(.title2).weight(.bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 4) {
                Text("\(order.createdAt.formatted(date: .abbreviated, time: .omitted)) · Order \(order.shortCode)")
                    .font(.app(.footnote))
                Button {
                    UIPasteboard.general.string = order.shortCode
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.app(.footnote))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy order number")
            }
            .foregroundStyle(Theme.TicketColor.dim)
            .padding(.vertical, -10)
        }
        .foregroundStyle(Theme.TicketColor.cream)
        .padding(.horizontal, 20)
        .padding(.top, TicketShape.notch + 8)
        .padding(.bottom, 14)
    }

    private var perforation: some View {
        Line()
            .stroke(Theme.TicketColor.rule, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .frame(height: 1.5)
            .padding(.horizontal, 20)
            .accessibilityHidden(true)
    }

    private func line(art: Illustration, title: String, detail: String, cents: Int) -> some View {
        HStack(spacing: 12) {
            IllustrationTile(art: art, size: 50, corner: 14, fill: Theme.TicketColor.cream, inset: 0.08)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.app(.subheadline).weight(.semibold))
                Text(detail).font(.app(.caption)).foregroundStyle(Theme.TicketColor.dim)
            }
            Spacer(minLength: 8)
            Text(cents.asMoney)
                .font(.app(.subheadline).weight(.semibold).monospacedDigit())
                .accessibilityLabel(OrderDetailView.spoken(cents))
        }
        .foregroundStyle(Theme.TicketColor.cream)
        .accessibilityElement(children: .combine)
    }

    private var trail: some View {
        HStack(spacing: 0) {
            ForEach(order.journeySteps, id: \.self) { step in
                VStack(spacing: 6) {
                    Circle()
                        .fill(Theme.TicketColor.cream)
                        .frame(width: 12, height: 12)
                        .background(Circle().fill(Theme.TicketColor.cream.opacity(0.3)).frame(width: 20, height: 20))
                    Text(step)
                        .font(.app(.caption2))
                        .foregroundStyle(Theme.TicketColor.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        // The line joining the stops runs from the first dot to the last:
        // half a column in from each edge.
        .background(alignment: .top) {
            GeometryReader { geo in
                let inset = geo.size.width / CGFloat(max(order.journeySteps.count, 1)) / 2
                Rectangle()
                    .fill(Theme.TicketColor.cream.opacity(0.85))
                    .frame(width: max(0, geo.size.width - inset * 2), height: 2)
                    .offset(x: inset, y: 5)
            }
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Finished: " + order.journeySteps.joined(separator: ", "))
    }

    private var outcomeBand: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(order.ticketOutcome).font(.app(.title3).weight(.bold))
                Text(order.ticketOutcomeDetail)
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.TicketColor.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.TicketColor.cream)
            Spacer(minLength: 10)
            CalendarTile(date: order.ticketDate)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 34)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                PleatStripes().opacity(0.07)
                Line()
                    .stroke(Theme.TicketColor.rule, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .frame(height: 1.5)
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func receiptRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Theme.TicketColor.dim)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().foregroundStyle(Theme.TicketColor.cream)
                .multilineTextAlignment(.trailing)
        }
        .font(.app(.subheadline))
        .accessibilityElement(children: .combine)
    }

    private func place(_ title: String, _ lines: [String?]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.app(.footnote).weight(.semibold)).foregroundStyle(Theme.TicketColor.cream)
            Text(lines.compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "\n"))
                .font(.app(.footnote))
                .foregroundStyle(Theme.TicketColor.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Buttons

    private var buttons: some View {
        VStack(spacing: 10) {
            if let rebook {
                Button(action: rebook) {
                    Label("Book this again", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(InkButtonStyle())
                .controlSize(.large)
            }
            Button { flip() } label: {
                Text(flipped ? "View order" : "View receipt")
                    .font(.app(.body).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.surface, in: Capsule())
                    .contentTransition(.opacity)
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("order-ticket-flip")
        }
    }

    private func flip() {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.6, dampingFraction: 0.82)) {
            flipped.toggle()
        }
    }

    // MARK: - Derived

    private var tierArt: Illustration {
        ServiceOption.all.first { $0.id == order.serviceTier }?.illustration ?? .van
    }

    private var moreItemsText: String? {
        let extra = (order.orderItems?.count ?? 0) - 3
        return extra > 0 ? "and \(extra) more on the receipt" : nil
    }

    private var driversText: String? {
        let names = order.finishedLegs.compactMap(\.courierName)
        var seen = Set<String>()
        let unique = names.filter { seen.insert($0).inserted }
        return unique.isEmpty ? nil : unique.joined(separator: ", ")
    }
}

// MARK: - Shape, flip and layout

extension Theme {
    /// The ticket's own palette. A step deeper than the accent so the cream
    /// type clears 4.5:1 everywhere on the gradient, the dimmed type included
    /// (ThemeContrastTests checks both ends).
    enum TicketColor {
        static let top = Color(red: 0x9E / 255, green: 0x47 / 255, blue: 0x2C / 255)
        static let bottom = Color(red: 0x7E / 255, green: 0x33 / 255, blue: 0x1D / 255)
        static let cream = Color(red: 1, green: 0xF6 / 255, blue: 0xEE / 255)
        static let dim = cream.opacity(dimOpacity)
        static let dimOpacity = 0.88
        static let rule = cream.opacity(0.3)
    }
}

/// A rounded card with a half-circle bitten out of the top (where the badge
/// sits) and a smaller one out of the bottom, like a torn-off ticket.
struct TicketShape: Shape {
    static let notch: CGFloat = 30
    static let bottomNotch: CGFloat = 22

    func path(in rect: CGRect) -> Path {
        let card = Path(roundedRect: rect, cornerRadius: 28, style: .continuous)
        var bites = Path()
        bites.addEllipse(in: CGRect(x: rect.midX - Self.notch, y: rect.minY - Self.notch,
                                    width: Self.notch * 2, height: Self.notch * 2))
        bites.addEllipse(in: CGRect(x: rect.midX - Self.bottomNotch, y: rect.maxY - Self.bottomNotch,
                                    width: Self.bottomNotch * 2, height: Self.bottomNotch * 2))
        return card.subtracting(bites)
    }
}

private extension View {
    func ticketFace() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                TicketShape()
                    .fill(LinearGradient(colors: [Theme.TicketColor.top, Theme.TicketColor.bottom],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: Color(red: 0.48, green: 0.2, blue: 0.12).opacity(0.3), radius: 16, y: 12)
            }
    }
}

/// Turns one face of the card. The angle is animated, and each face shows
/// itself only on its own half of the turn, which is what stops the back's
/// text showing through the front mid-flip (SwiftUI has no backface culling).
/// With Reduce Motion on, the faces cross-fade instead.
struct TicketFlip: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool
    let flat: Bool

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    static func showsFace(isBack: Bool, at angle: Double) -> Bool {
        isBack ? angle >= 90 : angle < 90
    }

    func body(content: Content) -> some View {
        let showing = Self.showsFace(isBack: isBack, at: angle)
        if flat {
            content.opacity(isBack ? angle / 180 : 1 - angle / 180)
        } else {
            content
                .rotation3DEffect(.degrees(isBack ? angle - 180 : angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .opacity(showing ? 1 : 0)
        }
    }
}

/// Lays its children on top of each other at the height of the tallest, so
/// the front and back of the card are the same size whichever holds more.
struct EqualHeightStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// Fine diagonal pleats behind the outcome band.
private struct PleatStripes: View {
    var body: some View {
        Canvas { context, size in
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                context.stroke(p, with: .color(.white), lineWidth: 2)
                x += 13
            }
        }
    }
}

/// A page off a desk calendar, tilted: the day it finished.
private struct CalendarTile: View {
    let date: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.app(size: 11, relativeTo: .caption2).weight(.bold))
                .kerning(0.8)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(Color(red: 0.72, green: 0.2, blue: 0.13))
            Text(date.formatted(.dateTime.day()))
                .font(.app(size: 28, relativeTo: .title).weight(.heavy))
                .foregroundStyle(Theme.TicketColor.top)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
        }
        .frame(width: 56)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 4)
        .rotationEffect(.degrees(-8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(date: .long, time: .omitted))
    }
}
