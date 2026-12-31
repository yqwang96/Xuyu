import Foundation
import Testing
@testable import TimeCore

private let editCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}()

private func instant(_ date: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    editCalendar.date(from: DateComponents(year: 2026, month: 12, day: date, hour: hour, minute: minute, second: second))!
}

@Test func clockWheelsPreserveDayAndDoNotCarry() {
    let original = instant(28, 23, 59, 42)
    var clock = ClockSelection(original, in: editCalendar)
    #expect(clock.instant(in: editCalendar) == original)
    clock.minute = 0
    #expect(clock.instant(in: editCalendar) == instant(28, 23, 0))
    clock.hour = 0
    #expect(clock.instant(in: editCalendar) == instant(28, 0, 0))
    clock.useTime(of: instant(29, 11, 42, 30), in: editCalendar)
    #expect(clock.instant(in: editCalendar) == instant(28, 11, 42))
    clock.hour = 24
    #expect(clock.instant(in: editCalendar) == nil)
    clock.hour = 12
    clock.minute = -1
    #expect(clock.instant(in: editCalendar) == nil)
}

@Test func explicitMinuteStepsRetainElapsedTimeAcrossMidnight() {
    var clock = ClockSelection(instant(28, 23, 58, 32), in: editCalendar)
    clock.shift(5, in: editCalendar)
    #expect(clock.instant(in: editCalendar) == instant(29, 0, 3))
    clock.shift(-15, in: editCalendar)
    #expect(clock.instant(in: editCalendar) == instant(28, 23, 48))
    clock.minute = 12
    clock.shift(5, in: editCalendar)
    #expect(clock.instant(in: editCalendar) == instant(28, 23, 17))
}

@Test func calendarCanChangeOneDateWithoutRetimingOtherEndpoints() throws {
    var draft = EditWindow(start: instant(27, 23, 50, 5), end: instant(27, 0, 40, 38))
    draft.hasStop = true
    draft.stopStart = instant(27, 23, 55)
    draft.stopEnd = instant(27, 0, 10)
    let end = try #require(draft.moved(to: instant(28, 8, 0), in: editCalendar, only: \.end))
    #expect(end.end == instant(28, 0, 40, 38))
    #expect(end.start == draft.start && end.stopEnd == draft.stopEnd)
    let valid = try #require(end.moved(to: instant(28, 10, 11), in: editCalendar, only: \.stopEnd))
    #expect(valid.problem(now: instant(29, 8, 0), replacing: nil) == nil)
    #expect(valid.stopStart == draft.stopStart && valid.paused == 900)
    let earlier = try #require(valid.moved(to: instant(26, 10, 0), in: editCalendar, only: \.start))
    #expect(earlier.start == instant(26, 23, 50, 5) && earlier.end == valid.end)
    let previous = try #require(earlier.moved(to: instant(26, 10, 0), in: editCalendar, only: \.stopStart))
    #expect(previous.stopStart == instant(26, 23, 55) && previous.stopEnd == valid.stopEnd)
}

@Test func wheelRejectsSkippedHoursAndKeepsRepeatedHourOccurrence() throws {
    var ny = Calendar(identifier: .gregorian)
    ny.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    let beforeGap = try #require(ny.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 55)))
    var spring = ClockSelection(beforeGap, in: ny)
    spring.hour = 2
    #expect(spring.instant(in: ny) == nil)
    spring.hour = 1
    spring.shift(5, in: ny)
    #expect(spring.hour == 3 && spring.minute == 0)

    let first = try #require(ny.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 1, minute: 20)))
    for value in [first, first.addingTimeInterval(3600)] {
        var fall = ClockSelection(value, in: ny)
        fall.minute = 35
        #expect(fall.instant(in: ny) == value.addingTimeInterval(900))
    }
}

@Test func durationsKeepTheEndInstantAndHandleMidnight() {
    let end = instant(29, 0, 10, 22)
    var draft = EditWindow(start: instant(28, 23, 50), end: end)
    for minutes in [15, 30, 60, 120] {
        draft.setMinutes(minutes)
        #expect(draft.end == end)
        #expect(draft.duration == Double(minutes) * 60)
        #expect(draft.problem(now: end, replacing: nil) == nil)
    }
    draft.setMinutes(30)
    #expect(draft.start == instant(28, 23, 40, 22))
    let original = Span(.sleep, from: instant(28, 22, 30), to: draft.start)
    #expect(draft.problem(now: end, replacing: original) != nil)
    #expect(draft.problem(now: end.addingTimeInterval(-1), replacing: nil) != nil)
    draft.start = end
    #expect(draft.problem(now: end, replacing: nil) != nil)
}

@Test func moveCalendarDayKeepsCrossDayTimesAndStops() throws {
    var draft = EditWindow(start: instant(28, 23, 45, 7), end: instant(29, 0, 30, 9))
    draft.hasStop = true
    draft.stopStart = instant(28, 23, 55)
    draft.stopEnd = instant(29, 0, 5)
    let moved = try #require(draft.moved(to: instant(26, 12, 0), in: editCalendar))
    #expect(moved.start == instant(26, 23, 45, 7))
    #expect(moved.end == instant(27, 0, 30, 9))
    #expect(moved.stopInterval == DateInterval(start: instant(26, 23, 55), end: instant(27, 0, 5)))
    #expect(moved.paused == 600)
    #expect(moved.problem(now: instant(29, 8, 40), replacing: nil) == nil)
    #expect(draft.start == instant(28, 23, 45, 7))
}

@Test func invalidStopsCannotBecomeNegativeTravel() throws {
    var draft = EditWindow(start: instant(28, 8, 0), end: instant(28, 8, 45))
    draft.hasStop = true
    draft.stopStart = instant(28, 8, 30)
    draft.stopEnd = instant(28, 8, 10)
    #expect(!draft.hasValidStop && draft.stopInterval == nil)
    draft.stopStart = instant(28, 7, 59)
    #expect(draft.problem(now: draft.end, replacing: nil) != nil)
    draft.stopStart = draft.start
    draft.stopEnd = draft.end
    #expect(!draft.hasValidStop)
    draft.suggestStop()
    #expect(draft.hasValidStop)
    let parts = try Journey.pieces(start: draft.start, end: draft.end, stop: draft.stopInterval)
    #expect(parts.filter { $0.activity == .commute }.reduce(0) { $0 + $1.duration } == draft.duration - draft.paused)
    draft.hasStop = false
    #expect(draft.paused == 0 && draft.stopInterval == nil)
}

@Test func missingDaylightSavingTimeRequiresConfirmation() {
    var ny = Calendar(identifier: .gregorian)
    ny.timeZone = TimeZone(identifier: "America/New_York")!
    func spring(_ day: Int, _ hour: Int) -> Date {
        ny.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: 30))!
    }
    let draft = EditWindow(start: spring(7, 2), end: spring(7, 3))
    #expect(draft.moved(to: spring(8, 12), in: ny) == nil)
    let valid = EditWindow(start: spring(7, 1), end: spring(7, 3))
    let moved = valid.moved(to: spring(8, 10), in: ny)
    #expect(moved?.duration == 3600.0)
}
