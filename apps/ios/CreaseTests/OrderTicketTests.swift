import Foundation
import Testing
@testable import Crease

/// The finished-order ticket (owner, 2026-12-09): which orders get it, and
/// what its receipt and bottom line say.
struct OrderTicketTests {
    private func order(
        _ status: OrderStatus,
        tier: String = "round_trip",
        subtotal: Int? = 2800,
        total: Int? = nil,
        items: [OrderItem]? = nil,
        legs: [DeliveryLeg]? = nil,
        created: Date = Date(timeIntervalSince1970: 1_796_400_000)
    ) -> Order {
        Order(
            id: UUID(), shortCode: "CR-4821", status: status, serviceTier: tier,
            estimateSubtotalCents: 2000, subtotalCents: subtotal, totalCents: total,
            deliveryFeeCents: 2995, serviceFeeCents: 0,
            pickupWindowStart: nil, pickupWindowEnd: nil, returnWindowStart: nil, returnWindowEnd: nil,
            estimatedReadyAt: nil, readyAt: nil, customerNotes: nil, cleanerNotes: nil,
            customerItemCount: nil, cleanerItemCount: nil, createdAt: created,
            cleaner: nil, address: nil, orderItems: items, deliveryLegs: legs
        )
    }

    private func leg(_ which: String, done: Date?) -> DeliveryLeg {
        DeliveryLeg(id: UUID(), leg: which, status: "delivered", provider: "shipday",
                    courierName: "Marcus T.", courierPhone: nil, courierVehicle: nil,
                    trackingUrl: nil, dropoffPincode: nil, pickedUpAt: nil, completedAt: done)
    }

    @Test func onlyOrdersWithNothingLeftToTrackGetTheTicket() {
        #expect(order(.delivered).showsTicket)
        #expect(order(.cancelled).showsTicket)
        // 'failed' keeps the detail screen: its handover rows explain what went wrong.
        #expect(!order(.failed).showsTicket)
        for status in [OrderStatus.scheduled, .atCleaner, .cleaning, .ready, .awaitingApproval] {
            #expect(!order(status).showsTicket)
        }
    }

    @Test func theReceiptAddsUpWithOrWithoutTheServersTotal() {
        // No settled total: the shop's count plus delivery.
        let counted = order(.delivered, subtotal: 2800)
        #expect(counted.cleaningCents == 2800)
        #expect(counted.receiptTotalCents == 5795)
        #expect(counted.otherFeesCents == 0)
        // Before the count, the estimate stands in for it.
        #expect(order(.cancelled, subtotal: nil).cleaningCents == 2000)
        // A settled total with tax or a tip in it: the rest shows as fees.
        let taxed = order(.delivered, subtotal: 2800, total: 6045)
        #expect(taxed.receiptTotalCents == 6045)
        #expect(taxed.otherFeesCents == 250)
    }

    @Test func theBottomLineSaysWhereItEndedAndWhen() {
        let home = Date(timeIntervalSince1970: 1_796_600_000)
        let delivered = order(.delivered, legs: [leg("pickup", done: home.addingTimeInterval(-86_400)), leg("return", done: home)])
        #expect(delivered.ticketOutcome == "Delivered")
        #expect(delivered.finishedAt == home)
        #expect(delivered.ticketDate == home)
        #expect(delivered.ticketOutcomeDetail.hasPrefix("Back at your door · "))
        // Pickup only ends at the counter, not the door.
        #expect(order(.delivered, tier: "pickup_only").ticketOutcomeDetail.hasPrefix("Collected from"))
        // A cancelled order is dated by its booking.
        let cancelled = order(.cancelled)
        #expect(cancelled.ticketOutcome == "Cancelled")
        #expect(cancelled.ticketDate == cancelled.createdAt)
        #expect(cancelled.ticketOutcomeDetail.hasPrefix("Booked "))
    }

    @Test func weighedLinesReadInPoundsAndCountedOnesInPieces() {
        let fold = OrderItem(id: UUID(), label: "Wash & fold", quantity: 14, unitPriceCents: 200)
        let shirts = OrderItem(id: UUID(), label: "Shirt", quantity: 3, unitPriceCents: 450)
        #expect(fold.amountText == "14 lb")
        #expect(shirts.amountText == "×3")
        #expect(fold.illustration == .folded)
        #expect(shirts.illustration == .drycleaning)
        #expect(OrderItem(id: UUID(), label: "Press only", quantity: 1, unitPriceCents: 300).illustration == .press)
    }

    @Test func eachFaceShowsOnlyOnItsOwnHalfOfTheTurn() {
        #expect(TicketFlip.showsFace(isBack: false, at: 0))
        #expect(TicketFlip.showsFace(isBack: false, at: 89))
        #expect(!TicketFlip.showsFace(isBack: false, at: 90))
        #expect(!TicketFlip.showsFace(isBack: true, at: 89))
        #expect(TicketFlip.showsFace(isBack: true, at: 90))
        #expect(TicketFlip.showsFace(isBack: true, at: 180))
    }
}
