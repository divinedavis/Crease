import MapKit
import PassKit
import SwiftUI

/// The receipt before the charge, and the last place every choice can still be
/// changed.
///
/// Crease is merchant of record on the whole order — one card charge covers the
/// cleaning and the couriers, and the shop is paid out of it afterwards by
/// whichever rail they signed up for. That is one payment for the customer,
/// which is the right experience, but it also means the app must show what the
/// money is buying before it takes any.
///
/// It is a screen of its own rather than a card on the map for a mechanical
/// reason: Stripe's sheet grows from the bottom by an amount only Stripe
/// decides — every wallet row it offers makes it taller — so anything low on
/// the screen gets covered exactly when it needs to be read. Here the money
/// sits above the fold of that sheet, where nothing can reach it.
///
/// Everything on it is live. The screen used to be a read-only bill: getting
/// the address, the shop, the bag or the tier wrong meant backing out to the
/// booking screen and losing the draft you had built. A checkout people have to
/// leave to correct something is a checkout people leave.
struct CheckoutView: View {
    @EnvironmentObject private var store: OrderStore
    @Environment(\.dismiss) private var dismiss

    /// The door, and the note that tells a courier which one. Bound rather than
    /// copied: the pin is editable from here and the map above has to move when
    /// it changes.
    @Binding var pickup: ResolvedAddress
    @Binding var dropoffNotes: String
    @Binding var cleaner: Cleaner?
    /// Which tier this is. Chosen on the booking screen; checkout only reads
    /// it. A Delivery/Pickup toggle used to live here, but it duplicated that
    /// choice and read as a control that did nothing.
    @Binding var selected: ServiceOption
    @Binding var serviceKind: ServiceKind
    @Binding var quantities: [UUID: Double]
    /// When the courier should come. `nil` is Now — as soon as one can get
    /// there — which is what every booking used to be with no way to say
    /// otherwise.
    @Binding var scheduledPickup: Date?
    /// Photos, care notes and the claim ticket gathered for the shop.
    @ObservedObject var extras: OrderExtras
    /// Hosts the on-device translation of the shop note while checkout is up.
    @ObservedObject var translator: NoteTranslator

    /// What the saved address is called, when it is one. Purely a label: the
    /// address itself travels in `pickup`.
    let addressLabel: String
    let menu: [ServiceItem]
    let lines: [(item: ServiceItem, entered: Double)]
    let cleaningCents: Int
    let serviceFeeCents: Int
    let taxCents: Int
    /// What the card is authorized for, which is more than the total: the shop
    /// has not opened the bag yet, and a hold with no headroom means any extra
    /// sock stops the order to ask. Shown because Stripe's own sheet will
    /// display this number, and a customer meeting it for the first time on the
    /// Pay button reads it as being overcharged.
    let holdCents: Int
    /// Anything that went wrong while paying. Rendered here rather than on the
    /// booking screen underneath: a full-screen cover hides its parent, so an
    /// error written there is an error nobody reads — a tap that looks like it
    /// did nothing at all.
    let errorMessage: String?
    let working: Bool
    let onPay: () -> Void

    @State private var signingIn = false
    @State private var editingPin = false
    @State private var editingNotes = false
    @State private var editingPhone = false
    @State private var choosingShop = false
    @State private var choosingItems = false
    @State private var scheduling = false
    @State private var explainingPayment = false
    /// The moment the arrival window was quoted from.
    ///
    /// Fixed at appear rather than read off `Date()` inside the window's
    /// computed property: that property is evaluated on every redraw, so the
    /// quoted window would creep forward a few seconds each time anything else
    /// on the screen changed — a time that moves while you look at it.
    @State private var quotedAt = Date()

    // MARK: - Derived money

    private var deliveryFeeCents: Int { selected.priceCents }
    private var totalCents: Int { cleaningCents + deliveryFeeCents + serviceFeeCents + taxCents }
    private var carriesCleaning: Bool { selected.carriesCleaning }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 18) {
                    if let errorMessage { errorBanner(errorMessage) }
                    mapCard
                    detailsCard
                    timeSection
                    summarySection
                    ShopExtrasCard(
                        extras: extras,
                        returnOnly: !carriesCleaning,
                        shops: store.cleaners,
                        cleaner: $cleaner
                    )
                    totals
                    paymentRow
                    holdNote
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .hostsNoteTranslation(translator)
        // Edge to edge: the cover itself is clear, so the booking can show
        // through while this screen is swiped away.
        .background(Color(.systemBackground).ignoresSafeArea())
        .safeAreaInset(edge: .bottom) { placeOrderBar }
        .edgeSwipeBack(enabled: !working) { dismiss() }
        .interactiveDismissDisabled(working)
        .task { await store.loadProfile() }
        .task(id: PinPoint(pickup.coordinate)) { await store.loadPickupWait(at: pickup.coordinate) }
        // A scheduled time belongs to the tier it was chosen under: switching
        // to a tier that collects nothing leaves a pickup time for a pickup
        // that never happens.
        .onChange(of: selected.id) { _, _ in
            if selected.pickupEtaMinutes == nil { scheduledPickup = nil }
        }
        .sheet(isPresented: $signingIn) {
            SignInSheet(title: "Sign in to book",
                        reason: "So we know whose bag it is and can tell you where it's got to. Everything you picked stays as it is.")
        }
        .sheet(isPresented: $editingPin) {
            // On the pin they already set (owner, 2026-11-22: "This pin isn't
            // where I set it in a previous screen"). Where the phone is only
            // when the pickup has no real point, which is what opening on the
            // current location was protecting against.
            PinConfirmView(address: pickup, shop: cleaner?.coordinate, startsAtCurrentLocation: pickup.isPlaceholderPoint) { confirmed, notes in
                pickup = confirmed
                // Only when they wrote one. The field in that sheet starts
                // empty every time, so treating a blank as an answer would
                // erase the instruction they set two taps ago.
                if !notes.isEmpty { dropoffNotes = notes }
                // That sheet has never dismissed itself — its callers do, and
                // this one has to as well or confirming leaves the map up over
                // the bill it was meant to correct.
                editingPin = false
            }
        }
        .sheet(isPresented: $editingNotes) {
            DropoffNotesView(notes: $dropoffNotes)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $editingPhone) {
            ContactPhoneView(phone: store.profile?.phone ?? "") { entered in
                await store.saveContactPhone(entered)
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $choosingShop) {
            CleanerPickerView(
                cleaners: store.cleaners,
                pickup: pickup.coordinate,
                selected: cleaner
            ) { picked in
                withAnimation(.easeInOut(duration: 0.3)) { cleaner = picked }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $choosingItems) {
            ServiceMenuView(
                shopName: cleaner?.name ?? "This shop",
                menu: menu,
                kind: $serviceKind,
                quantities: $quantities,
                extras: extras
            )
            .presentationDetents([.large])
        }
        .sheet(isPresented: $scheduling) {
            SchedulePickupView(
                title: timeTitle,
                earliest: earliestSchedulable,
                chosen: $scheduledPickup
            )
            .presentationDetents([.large])
        }
        .sheet(isPresented: $explainingPayment) {
            PaymentMethodsView(walletSupported: walletSupported, walletReady: walletReady)
                .presentationDetents([.medium])
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            CircleIconButton(symbol: "arrow.left", label: "Back") { dismiss() }
                .disabled(working)
            NumberedStepper(current: 3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func errorBanner(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.app(.footnote))
            .foregroundStyle(Theme.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.danger.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Map

    /// The route, small. The full-screen map on the booking screen answers
    /// "where is this going"; here the only question left is "is that my door",
    /// which is what Edit Pin is for.
    private var mapCard: some View {
        // A still image of the route, not a live map: nothing here is
        // interactive, and a live MapKit view keeps tiles loading and the GPU
        // compositing for a picture that never moves. Re-rendered only when
        // the pin, the shop, the width or light/dark mode change.
        RouteSnapshot(pickup: pickup.meetingPoint, shop: cleaner?.coordinate, shopName: cleaner?.name)
        .frame(height: 132)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button { editingPin = true } label: {
                Label("Edit Pin", systemImage: "mappin.and.ellipse")
                    .font(.app(.caption).weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.78), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(10)
            .disabled(working)
            .accessibilityLabel("Edit the pickup pin")
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Where and who

    private var detailsCard: some View {
        VStack(spacing: 0) {
            detailRow(
                symbol: "mappin.circle.fill",
                title: addressLabel,
                detail: pickup.oneLine,
                detailTint: Theme.muted
            ) { editingPin = true }

            // Nobody is collected from on a delivery-only order.
            if let spot = pickup.spot, selected.pickupEtaMinutes != nil {
                detailRow(
                    symbol: "figure.walk",
                    title: "Meet the driver at \(spot.line1)",
                    detail: "For this pickup only",
                    detailTint: Theme.muted
                ) { editingPin = true }
            }

            detailRow(
                symbol: "doc.text.fill",
                title: dropoffNotes.isEmpty
                    ? (pickup.spot != nil && selected.pickupEtaMinutes != nil ? "Notes for the driver" : "Meet at my door")
                    : dropoffNotes,
                detail: dropoffNotes.isEmpty ? "Add pickup instructions" : "Change pickup instructions",
                detailTint: Theme.accent
            ) { editingNotes = true }

            detailRow(
                symbol: "phone.fill",
                title: store.profile?.formattedPhone ?? "Add a phone number",
                detail: store.profile?.phone == nil ? "So the courier can reach you at the door" : nil,
                detailTint: Theme.muted
            ) { if store.isGuest { signingIn = true } else { editingPhone = true } }
        }
    }

    private func detailRow(
        symbol: String,
        title: String,
        detail: String?,
        detailTint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.app(size: 22).weight(.semibold))
                    .foregroundStyle(Theme.glyph)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.app(.body).weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.app(.subheadline))
                            .foregroundStyle(detailTint)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.app(.footnote).weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityElement(children: .combine)
    }

    // MARK: - When

    /// Pickup on every tier that collects a bag, delivery on the one that does
    /// not. Naming it "Delivery time" everywhere would promise a finished order
    /// back inside a twenty-minute window, which is not true of any dry
    /// cleaning anywhere — the return slot is chosen later, once the shop says
    /// the order is ready.
    private var timeTitle: String { selected.pickupEtaMinutes == nil ? "Delivery time" : "Pickup time" }

    /// Minutes until a driver reaches the door if the order is placed now: the
    /// typical wait near this door from recent real pickups, once there are
    /// enough of them, else the tier's own estimate (OrderStore.areaWait).
    /// Only on the tiers that actually send a driver to the customer.
    private var waitMinutes: Int? {
        store.pickupWaitMinutes(near: pickup.coordinate, tierEstimate: selected.pickupEtaMinutes)
    }

    /// The window a driver would arrive in if the order were placed now.
    private var standardWindow: (start: Date, end: Date)? {
        guard let minutes = waitMinutes else { return nil }
        let start = quotedAt.addingTimeInterval(Double(minutes) * 60)
        return (start, start.addingTimeInterval(20 * 60))
    }

    /// The first slot worth offering: an hour out, rounded up to the next half
    /// hour. Sooner than that is what Now already is.
    private var earliestSchedulable: Date {
        let hourOut = quotedAt.addingTimeInterval(3600)
        let interval: TimeInterval = 1800
        return Date(timeIntervalSinceReferenceDate:
            (hourOut.timeIntervalSinceReferenceDate / interval).rounded(.up) * interval)
    }

    @ViewBuilder private var timeSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "clock.fill")
                    .font(.app(size: 22).weight(.semibold))
                    .foregroundStyle(Theme.glyph)
                    .frame(width: 28)
                Text(timeTitle)
                    .font(.app(.body).weight(.semibold))
                Spacer(minLength: 8)
                Text(chosenTimeText)
                    .font(.app(.subheadline))
                    .foregroundStyle(Theme.muted)
            }

            if let standardWindow {
                HStack(spacing: 12) {
                    // "Now" with the wait (owner, 2026-12-14: "Instead of
                    // standard can we have something like 'now' and it show
                    // average wait times for that area for instant pickup?").
                    // The arrival window stays in the row above.
                    timeCard(
                        title: "Now",
                        detail: waitMinutes.map { "About \($0) min wait" } ?? "Next available driver",
                        isOn: scheduledPickup == nil
                    ) { scheduledPickup = nil }

                    timeCard(
                        title: "Schedule",
                        detail: scheduledPickup.map { atText($0) }
                            ?? "Earliest \(timeText(earliestSchedulable))",
                        isOn: scheduledPickup != nil
                    ) {
                        // Re-anchor the clock on the way in. `quotedAt` is
                        // fixed at appear so the quoted window cannot creep
                        // between redraws, but a checkout left open for half an
                        // hour then offers a slot barely twenty minutes out —
                        // and the carrier wants an hour's notice on a scheduled
                        // pickup. A tap is not a redraw, so this is the one
                        // place the clock is allowed to move.
                        quotedAt = Date()
                        scheduling = true
                    }
                }
            } else {
                // Return-only. The clothes are at the shop; when they come home
                // is the shop's answer to give, and the customer picks a slot
                // from the order once they do.
                Text("You'll choose a delivery window once \(cleaner?.name ?? "the shop") says your order is ready.")
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .softCard(padding: 14)
            }
        }
    }

    private var chosenTimeText: String {
        if let scheduledPickup { return atText(scheduledPickup) }
        if let standardWindow { return windowText(standardWindow.start, standardWindow.end) }
        return "When it's ready"
    }

    private func timeCard(
        title: String,
        detail: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(.subheadline).weight(.semibold))
                Text(detail)
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(isOn ? Theme.canvas : Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isOn ? Theme.ink : .clear, lineWidth: 2.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    // MARK: - What

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Order Summary")

            Button {
                // The shop is changed from its own row below; this opens the
                // bag, which is the thing people actually revise at checkout.
                if carriesCleaning { choosingItems = true } else { choosingShop = true }
            } label: {
                HStack(spacing: 12) {
                    shopTile
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cleaner?.name ?? "Choose a cleaner")
                            .font(.app(.body).weight(.bold))
                            .lineLimit(1)
                        if carriesCleaning, !lines.isEmpty {
                            ForEach(lines, id: \.item.id) { line in
                                Text(lineLabel(line))
                                    .font(.app(.subheadline))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                            }
                        } else {
                            Text(emptyBagLine)
                                .font(.app(.subheadline))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.app(.footnote).weight(.semibold))
                        .foregroundStyle(Theme.muted)
                }
                .softCard(padding: 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(working)
            .accessibilityElement(children: .combine)
            .accessibilityHint(carriesCleaning ? "Change what you're sending" : "Change the shop")

            Button { choosingShop = true } label: {
                Text("Change shop")
                    .font(.app(.footnote).weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            .disabled(working)
        }
    }

    /// The shop's initials in a tile, where a marketplace with logos would put
    /// one. Deterministic from the name so a shop looks the same on every
    /// screen it appears on.
    /// The bag as a picture: what's being cleaned, or the folded stack
    /// coming home on a return-only trip.
    private var shopTile: some View {
        IllustrationTile(
            art: carriesCleaning ? serviceKind.illustration : .folded,
            size: 56, corner: 16, fill: Theme.raised, inset: 0.1
        )
    }

    private var initials: String {
        let words = (cleaner?.name ?? "Crease")
            .split(separator: " ")
            .prefix(2)
            .compactMap { $0.first.map(String.init) }
        return words.joined().uppercased()
    }

    private var emptyBagLine: String {
        guard carriesCleaning else { return "Bringing your finished order home" }
        return menu.isEmpty ? "Loading this shop's prices…" : "Tap to choose what you're sending"
    }

    private func lineLabel(_ line: (item: ServiceItem, entered: Double)) -> String {
        line.item.isByWeight
            ? "\(line.item.label) - \(number(line.entered)) lb"
            : "\(line.item.label) - Qty \(Int(line.entered))"
    }

    // MARK: - Money

    private var totals: some View {
        VStack(spacing: 9) {
            if carriesCleaning {
                totalRow("Subtotal", cleaningCents.asMoney)
            }
            totalRow(
                "Delivery Fee",
                deliveryFeeCents == 0 ? "Free" : deliveryFeeCents.asMoney,
                valueTint: deliveryFeeCents == 0 ? Theme.accent : .primary
            )
            if serviceFeeCents + taxCents > 0 {
                totalRow("Taxes & Other Fees", (serviceFeeCents + taxCents).asMoney)
            }
            HStack {
                Text("TOTAL").font(.app(.body).weight(.semibold))
                Spacer()
                Text(totalCents.asMoney).font(.app(.title3).weight(.bold).monospacedDigit())
            }
            .padding(.top, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Total \(totalCents.asMoney)")
        }
    }

    private func totalRow(_ label: String, _ value: String, valueTint: Color = .primary) -> some View {
        HStack {
            Text(label).font(.app(.subheadline)).foregroundStyle(Theme.muted)
            Spacer()
            Text(value)
                .font(.app(.subheadline).monospacedDigit())
                .foregroundStyle(valueTint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
    }

    // MARK: - Payment

    /// Whether this device does Apple Pay at all — the hardware and the OS,
    /// before any question of cards.
    ///
    /// Separate from `walletReady` on purpose, and the distinction is what got
    /// version 1.0 rejected twice under guideline 2.1: PassKit is in the
    /// binary, the review iPad had no card in Wallet, so every trace of Apple
    /// Pay was hidden and the reviewer could not verify an integration that is
    /// genuinely there. A device that supports Apple Pay is told so — with the
    /// setup button Apple documents for exactly this state — instead of being
    /// shown a card icon and nothing else.
    private var walletSupported: Bool {
        PKPaymentAuthorizationController.canMakePayments()
    }

    /// Whether this device can actually pay with a wallet right now. Asked of
    /// PassKit rather than assumed: a row promising Apple Pay to a phone with
    /// no card set up is a row that lies about what the next tap does.
    private var walletReady: Bool {
        #if DEBUG
        // The state App Review's device was in, which no simulator can be put
        // into from the outside: Wallet cards are added through Wallet's own
        // UI, and the simulators ship with one. Same shape as the session
        // injection in Session.swift — a DEBUG-only launch argument, so the
        // build that goes to Apple has no such path in it at all.
        if ProcessInfo.processInfo.arguments.contains("-uiTestWalletEmpty") { return false }
        #endif
        return PKPaymentAuthorizationController.canMakePayments(
            usingNetworks: [.visa, .masterCard, .amex, .discover]
        )
    }

    /// What the row calls the payment method, in the three states PassKit
    /// actually has: a wallet ready to pay, a wallet that could be, and a
    /// device that has none.
    private var paymentRowTitle: String {
        if walletReady { return "Apple Pay" }
        return walletSupported ? "Apple Pay or card" : "Card"
    }

    private var paymentRow: some View {
        Button { explainingPayment = true } label: {
            HStack(spacing: 12) {
                Group {
                    if walletSupported {
                        HStack(spacing: 1) {
                            Image(systemName: "applelogo").font(.app(size: 11).weight(.medium))
                            Text("Pay").font(.app(size: 12, relativeTo: .caption).weight(.semibold))
                        }
                    } else {
                        Image(systemName: "creditcard.fill").font(.app(size: 13))
                    }
                }
                .foregroundStyle(.primary)
                .frame(width: 50, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.surface)
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(paymentRowTitle)
                        .font(.app(.body).weight(.medium))
                    // Only in the middle state, where the title alone would
                    // promise a sheet this device cannot open yet.
                    if walletSupported && !walletReady {
                        Text("No card in Wallet yet — set it up, or pay by card")
                            .font(.app(.caption))
                            .foregroundStyle(Theme.muted)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.app(.footnote).weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityElement(children: .combine)
        .accessibilityHint("What you can pay with")
    }

    /// Said before the card is taken, not discovered at cancellation. A fee
    /// somebody meets for the first time on their statement is a chargeback,
    /// however fair it was.
    private var holdNote: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("\(holdCents.asMoney) is held, not charged", systemImage: "lock.shield")
                .font(.app(.caption).weight(.semibold))
            Text(holdExplainer)
                .font(.app(.caption2))
                .foregroundStyle(Theme.muted)
            Text("Cancel before a driver is assigned and you pay nothing. After that, the trip we've already paid for is kept.")
                .font(.app(.caption2))
                .foregroundStyle(Theme.muted)
        }
        .softCard(padding: 14)
        .accessibilityElement(children: .combine)
    }

    private var holdExplainer: String {
        carriesCleaning
            ? "We hold exactly what this comes to — never more. \(cleaner?.name ?? "The shop") counts the bag, and if it matches what you picked you pay \(totalCents.asMoney) and nothing else. If they count more, we ask you before taking another penny."
            : "You've already settled the cleaning with \(cleaner?.name ?? "the shop"), so this is the trip home and nothing else."
    }

    // MARK: - The charge

    private var placeOrderBar: some View {
        let empty = carriesCleaning && lines.isEmpty
        return TotalBar(
            amount: empty ? nil : totalCents.asMoney,
            note: "Total · \(paymentRowTitle)",
            action: empty ? "Choose what you're sending" : store.isGuest ? "Sign in to book" : "Place order",
            busy: working,
            enabled: cleaner != nil,
            accessibilityText: buttonLabel
        ) {
            if empty { choosingItems = true } else if store.isGuest { signingIn = true } else { onPay() }
        }
        .padding(.top, 8)
        .background(Theme.canvas.opacity(0.94))
    }

    private var buttonLabel: String {
        if carriesCleaning && lines.isEmpty { return "Choose what you're sending" }
        if store.isGuest { return "Sign in to book · \(totalCents.asMoney)" }
        return "Place Order · \(totalCents.asMoney)"
    }

    // MARK: - Map framing

    // MARK: - Formatting

    private func timeText(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    private func windowText(_ start: Date, _ end: Date) -> String {
        "\(start.formatted(.dateTime.hour().minute())) - \(end.formatted(.dateTime.hour().minute()))"
    }

    /// A scheduled slot can be tomorrow, and a bare "9:30 PM" for tomorrow is
    /// how someone waits by the door on the wrong evening.
    private func atText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? timeText(date)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}

// MARK: - Pickup instructions

/// Where the courier should stand, in the customer's own words.
///
/// A separate sheet rather than a field on the checkout because it is typing,
/// and typing under a keyboard that covers the total is how people lose track
/// of what they are paying.
struct DropoffNotesView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var notes: String

    @State private var draft = ""
    @FocusState private var focused: Bool

    private static let suggestions = [
        "Meet at my door",
        "Meet outside",
        "Buzz apartment",
        "Leave with the doorman",
    ]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Tell the courier where to find you. Anything here is shown to the driver on both legs.")
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)

                HStack(alignment: .top, spacing: 8) {
                    TextField("Meet at my door", text: $draft, axis: .vertical)
                        .lineLimit(3, reservesSpace: true)
                        .focused($focused)
                        .padding(12)
                        .background(Color(.secondarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    // Spoken, then (with Apple Intelligence) made into one
                    // line a courier can read at a glance.
                    DictateButton(text: $draft) { await OnDeviceLanguage.courierNote(from: $0) }
                }

                FlowingChips(options: Self.suggestions) { draft = $0 }

                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("Pickup instructions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        notes = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                draft = notes
                focused = true
            }
        }
    }
}

/// The common answers, one tap each. Most people's instruction is one of four
/// sentences, and typing it on a phone is the reason the field was left blank.
private struct FlowingChips: View {
    let options: [String]
    let onPick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(stride(from: 0, to: options.count, by: 2)), id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(options[row..<min(row + 2, options.count)], id: \.self) { option in
                        Button { onPick(option) } label: {
                            Text(option)
                                .font(.app(.footnote).weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

// MARK: - Contact number

/// The number a courier dials from the doorstep.
///
/// Saved to the profile rather than to the order: it is the same number on
/// every booking, and asking for it once is the difference between a courier
/// who can call and one who leaves.
struct ContactPhoneView: View {
    @Environment(\.dismiss) private var dismiss

    let phone: String
    let onSave: (String) async -> Bool

    @State private var draft = ""
    @State private var saving = false
    @State private var failed = false
    @FocusState private var focused: Bool

    /// Ten digits, or eleven starting with a country code. Checked here so a
    /// half-typed number is caught before it becomes the only way to reach
    /// someone whose clothes have already left the house.
    private var isValid: Bool {
        let digits = draft.filter(\.isNumber)
        return digits.count == 10 || (digits.count == 11 && digits.hasPrefix("1"))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Couriers call this number if they can't find you at the door. It is shared with the driver on an active order and with nobody else.")
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)

                TextField("(555) 555-0123", text: $draft)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .font(.app(.title3))
                    .focused($focused)
                    .padding(14)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                if failed {
                    Text("Couldn't save that number. Please try again.")
                        .font(.app(.footnote))
                        .foregroundStyle(Theme.danger)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("Phone number")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            saving = true
                            failed = !(await onSave(draft))
                            saving = false
                            if !failed { dismiss() }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(!isValid || saving)
                }
            }
            .onAppear {
                draft = phone
                focused = true
            }
        }
    }
}

// MARK: - Scheduling

// SchedulePickupView lives in WheelSchedulePicker.swift.

// MARK: - What you can pay with

/// What the Place Order button is about to open.
///
/// The payment method is chosen inside Stripe's own sheet, which is where the
/// card details live and the only place they are ever typed. This sheet exists
/// so the row above it is an explanation rather than a promise the screen
/// cannot keep.
struct PaymentMethodsView: View {
    @Environment(\.dismiss) private var dismiss
    /// This device does Apple Pay; whether it has a card in Wallet yet.
    let walletSupported: Bool
    let walletReady: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(explainer)
                    .font(.app(.subheadline))

                // The middle state gets Apple's own setup button rather than a
                // sentence about Wallet. It is the control Apple documents for
                // a device that supports Apple Pay and has no card on it, and
                // it is the one thing on this screen that proves the
                // integration without asking anyone to go and provision a card
                // first — which is precisely what App Review could not do.
                if walletSupported && !walletReady {
                    SetUpApplePayButton()
                        .frame(height: 48)
                        .accessibilityLabel("Set up Apple Pay")
                }

                Label("Crease never sees or stores your card. It goes straight to Stripe.", systemImage: "lock.shield")
                    .font(.app(.footnote))
                    .foregroundStyle(Theme.muted)

                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .navigationTitle("Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }

    private var explainer: String {
        if walletReady {
            return "Tap Place Order and Apple Pay opens first — one authentication, no card to type. A card or bank account can be chosen from the same sheet."
        }
        if walletSupported {
            return "Crease takes Apple Pay, and this device supports it but has no card in Wallet yet. Add one below and Apple Pay opens first at checkout. Either way, tapping Place Order opens a secure sheet where a card can be entered instead."
        }
        return "Tap Place Order and a secure sheet opens where you can enter a card. This device doesn't support Apple Pay."
    }
}

/// Apple's own "Set up Apple Pay" button, which opens Wallet.
///
/// PassKit's, not a drawing of one: `PKPaymentButton` with the `.setUp` type is
/// what Apple specifies for a device that can do Apple Pay but has no card, and
/// a hand-rolled lookalike is both against the guidelines and the sort of thing
/// a reviewer discounts. SwiftUI's `PayWithApplePayButton` only covers the pay
/// case, so this is the UIKit control.
private struct SetUpApplePayButton: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PKPaymentButton {
        let button = PKPaymentButton(paymentButtonType: .setUp, paymentButtonStyle: .automatic)
        button.cornerRadius = 12
        button.addTarget(context.coordinator, action: #selector(Coordinator.open), for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: PKPaymentButton, context: Context) {}

    final class Coordinator: NSObject {
        @objc func open() { PKPassLibrary().openPaymentSetup() }
    }
}

// MARK: - Route picture

/// The pickup-to-shop route as one rendered image (MKMapSnapshotter), with
/// the two pins and the dashed line drawn on top.
struct RouteSnapshot: View {
    let pickup: CLLocationCoordinate2D
    let shop: CLLocationCoordinate2D?
    let shopName: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    private struct Key: Equatable {
        let pickup: PinPoint
        let shop: PinPoint?
        let width: Int
        let dark: Bool
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(.secondarySystemBackground)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .transition(.opacity)
                }
            }
            .task(id: Key(pickup: PinPoint(pickup), shop: shop.map(PinPoint.init), width: Int(geo.size.width), dark: scheme == .dark)) {
                guard geo.size.width > 0 else { return }
                let rendered = await render(size: CGSize(width: geo.size.width, height: geo.size.height))
                withAnimation(.easeOut(duration: 0.2)) { image = rendered }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(shopName.map { "Map of the route from your pickup to \($0)" } ?? "Map of your pickup point")
    }

    private var region: MKCoordinateRegion {
        guard let shop else {
            return MKCoordinateRegion(center: pickup, span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006))
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (pickup.latitude + shop.latitude) / 2,
                                           longitude: (pickup.longitude + shop.longitude) / 2),
            span: MKCoordinateSpan(latitudeDelta: abs(pickup.latitude - shop.latitude) * 2.4 + 0.006,
                                   longitudeDelta: abs(pickup.longitude - shop.longitude) * 2.4 + 0.006)
        )
    }

    private func render(size: CGSize) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = size
        options.scale = displayScale
        options.pointOfInterestFilter = .excludingAll
        options.traitCollection = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }

        // Resolved by hand: the renderer does not run under the snapshot's
        // trait collection, and ink is black or white depending on it.
        let accent: UIColor = scheme == .dark ? .white : .black
        let glyph: UIColor = scheme == .dark ? .black : .white
        let warn = UIColor(Theme.warn)
        let format = UIGraphicsImageRendererFormat()
        format.scale = displayScale
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            snapshot.image.draw(at: .zero)
            let home = snapshot.point(for: pickup)
            if let shop {
                let there = snapshot.point(for: shop)
                let line = UIBezierPath()
                line.move(to: home)
                line.addLine(to: there)
                line.lineWidth = 3
                line.lineCapStyle = .round
                line.setLineDash([2, 8], count: 2, phase: 0)
                accent.setStroke()
                line.stroke()
                drawPin(at: there, symbol: "building.2.fill", color: warn, glyph: .white, in: ctx.cgContext)
            }
            drawPin(at: home, symbol: "house.fill", color: accent, glyph: glyph, in: ctx.cgContext)
        }
    }

    private func drawPin(at point: CGPoint, symbol: String, color: UIColor, glyph: UIColor, in cg: CGContext) {
        let r: CGFloat = 13
        let circle = UIBezierPath(ovalIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2))
        cg.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.3).cgColor)
        color.setFill()
        circle.fill()
        cg.setShadow(offset: .zero, blur: 0, color: nil)
        glyph.setStroke()
        circle.lineWidth = 2
        circle.stroke()
        let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        if let icon = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(glyph, renderingMode: .alwaysOriginal) {
            icon.draw(at: CGPoint(x: point.x - icon.size.width / 2, y: point.y - icon.size.height / 2))
        }
    }
}
