import Foundation

/// What a finished order's ticket says, worked out apart from the view so the
/// arithmetic and the wording can be tested without drawing anything.
///
/// The ticket (owner, 2026-12-09: "can we have this view for the orders or
/// past orders") is a card with the order on the front and the receipt on the
/// back. It replaces the tracking screen only once there is nothing left to
/// track: a delivered order, or a cancelled one.
extension Order {
    /// Delivered and cancelled orders open as the ticket. 'failed' keeps the
    /// detail screen, whose handover rows say what went wrong and where the
    /// bag is, which a receipt has no room for.
    var showsTicket: Bool { status == .delivered || status == .cancelled }

    /// The shop's part of the bill: their count once they have made it, the
    /// booking's estimate before.
    var cleaningCents: Int { subtotalCents ?? estimateSubtotalCents }

    /// What the order came to. The server's total, when it has settled one,
    /// carries tax and tip too; without it the parts the phone knows about.
    var receiptTotalCents: Int {
        totalCents ?? (cleaningCents + deliveryFeeCents + serviceFeeCents)
    }

    /// Everything in the total that is neither cleaning nor delivery: the
    /// service fee, tax and tip, which the app does not get line by line.
    var otherFeesCents: Int {
        max(0, receiptTotalCents - cleaningCents - deliveryFeeCents)
    }

    /// When the bag came home (or was collected): the last leg to finish.
    var finishedAt: Date? {
        finishedLegs.compactMap(\.completedAt).max()
    }

    /// The ticket's bottom line, in words.
    var ticketOutcome: String {
        status == .cancelled ? "Cancelled" : "Delivered"
    }

    /// Under the outcome: where it ended up and when.
    var ticketOutcomeDetail: String {
        if status == .cancelled {
            return "Booked \(createdAt.formatted(date: .abbreviated, time: .omitted))"
        }
        let place = isPickupOnly ? "Collected from \(cleaner?.name ?? "the shop")" : "Back at your door"
        guard let done = finishedAt else { return place }
        return "\(place) · \(done.formatted(.dateTime.weekday(.abbreviated).hour().minute()))"
    }

    /// The date on the little calendar: the day it finished, or the day a
    /// cancelled order was booked.
    var ticketDate: Date {
        status == .cancelled ? createdAt : (finishedAt ?? readyAt ?? createdAt)
    }
}

extension OrderItem {
    /// "14 lb" for a weighed line, "×3" for counted pieces. Order items carry
    /// no unit, so weight is read off the label the same way the usual order's
    /// summary reads it.
    var amountText: String {
        label.lowercased().contains("wash") ? "\(quantity) lb" : "×\(quantity)"
    }

    /// The picture for the line on the ticket.
    var illustration: Illustration {
        let l = label.lowercased()
        if l.contains("wash") { return .folded }
        if l.contains("press") { return .press }
        if l.contains("bed") || l.contains("duvet") || l.contains("comforter") { return .bedding }
        return .drycleaning
    }
}
