import Testing
@testable import Crease

/// Delivery as soon as possible (owner, 2026-12-10) only while a courier can
/// reach the shop open and get the clothes home before the delivery day ends.
struct ScheduleReturnTests {
    @Test func asSoonAsPossibleRunsFromNineUntilAnHourBeforeEveningCloses() {
        #expect(!ScheduleReturnView.offersAsap(atHour: 8))
        #expect(ScheduleReturnView.offersAsap(atHour: 9))
        #expect(ScheduleReturnView.offersAsap(atHour: 18))
        #expect(!ScheduleReturnView.offersAsap(atHour: 19), "the last hour is too late for an on-demand courier")
        #expect(!ScheduleReturnView.offersAsap(atHour: 23))
        #expect(ScheduleReturnView.asapSpan == 2 * 60 * 60)
    }
}
