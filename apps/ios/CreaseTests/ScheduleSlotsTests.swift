import Foundation
import Testing
@testable import Crease

/// The day / time / AM-PM wheels of the schedule picker (owner, 2026-12-14).
struct ScheduleSlotsTests {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func theTimeWheelReadsLikeAClock() {
        #expect(ScheduleSlots.times.count == 24)
        #expect(ScheduleSlots.times.prefix(3) == ["12:00", "12:30", "1:00"])
        #expect(ScheduleSlots.times.last == "11:30")
    }

    @Test func theFirstSlotIsTheNextHalfHour() {
        let slots = ScheduleSlots(earliest: at(14, 6, 41), calendar: calendar)
        #expect(slots.earliest == at(14, 7, 0))
        #expect(ScheduleSlots(earliest: at(14, 7, 30), calendar: calendar).earliest == at(14, 7, 30))
    }

    @Test func threeWheelsMakeOneTimeAndBack() {
        let slots = ScheduleSlots(earliest: at(14, 7, 0), calendar: calendar)
        let evening = at(15, 19, 30)
        let parts = slots.parts(of: evening)
        #expect(parts == ScheduleSlots.Parts(day: 1, time: 15, period: 1))
        #expect(slots.date(parts) == evening)
        #expect(slots.date(ScheduleSlots.Parts(day: 2, time: 0, period: 0)) == at(16, 0, 0))   // 12:00 AM
        #expect(slots.date(ScheduleSlots.Parts(day: 2, time: 0, period: 1)) == at(16, 12, 0))  // 12:00 PM
    }

    @Test func aTimeBeforeTheFirstSlotIsPulledUpToIt() {
        let slots = ScheduleSlots(earliest: at(14, 7, 0), calendar: calendar)
        let sixToday = slots.date(ScheduleSlots.Parts(day: 0, time: 12, period: 0))
        #expect(slots.clamped(sixToday) == at(14, 7, 0))
        #expect(slots.clamped(at(30, 9, 0)) == slots.latest)
        #expect(slots.days.count == ScheduleSlots.days)
    }

    @Test func theCaptionSaysWhenInWords() {
        let slots = ScheduleSlots(earliest: at(14, 7, 0), calendar: calendar)
        let now = at(14, 5, 40)
        #expect(slots.caption(for: at(14, 8, 0), now: now).hasPrefix("Today, in 2 hours"))
        #expect(slots.caption(for: at(15, 8, 0), now: now) == "Tomorrow, in 26 hours")
    }
}
