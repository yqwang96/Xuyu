import Foundation
import Testing
@testable import TimeCore

private let local: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    c.firstWeekday = 1
    return c
}()

private func moment(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ minute: Int = 0, cal: Calendar = local) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: minute))!
}

@Test func partialWeekUsesSameWeekdayAndTime() throws {
    // Wednesday of a New Year week. A later Wednesday entry from last week
    // must not be counted in the comparison.
    let now = moment(2026, 12, 30, 11, 30)
    let ledger = Ledger([
        Entry(.change(.work, note: "项目"), at: moment(2026, 12, 23, 10)),
        Entry(.change(.life, note: ""), at: moment(2026, 12, 23, 18)),
        Entry(.change(.untracked, note: ""), at: moment(2026, 12, 25)),
        Entry(.change(.commute, note: ""), at: moment(2026, 12, 30, 8)),
        Entry(.change(.work, note: "项目"), at: moment(2026, 12, 30, 9))
    ], now: now, calendar: local)
    let week = TimeAnalysis(ledger, period: .week, at: now)
    #expect(week.range.start == moment(2026, 12, 28))
    #expect(week.range.end == moment(2027, 1, 4))
    #expect(week.previousRange?.end == moment(2026, 12, 23, 11, 30))
    #expect(week.previous?[.work] == 5400)
    #expect(week.totals.duration(.workAndCommute) == 12600)
    #expect(week.difference(.workAndCommute) == 7200)
    #expect(week.recordedDays == 1)
    #expect(week.buckets.count == 7)
    #expect(week.buckets[0].totals.recorded == 0 && !week.buckets[0].future)
    #expect(week.buckets.filter(\.future).count == 4)
    #expect(week.totals[.untracked] == 56 * 3600)
    #expect(week.totals.elapsed == now.timeIntervalSince(week.range.start))
    #expect(week.totals.fraction(.work) == 2.5 / 3.5)
    #expect(week.totals.fraction(.untracked) == nil)
    #expect(week.totals.ranked == [.work, .commute])
    #expect(week.tags.first?.duration == 9000)
    let csv = ledger.csv(days: week.days)
    #expect(csv.contains("2026-12-30T11:30:00"))
    #expect(!csv.contains("2027-01-01"))
    #expect(!csv.contains("2026-12-23"))
}

@Test func calendarMonthsLeapYearsAndNoBaseline() {
    let now = moment(2024, 3, 31, 10)
    let ledger = Ledger([Entry(.change(.life, note: ""), at: moment(2024, 2, 1))], now: now, calendar: local)
    let february = TimeAnalysis(ledger, period: .month, at: moment(2024, 2, 29))
    #expect(february.buckets.count == 29)
    #expect(february.previousRange?.start == moment(2024, 1, 1))
    #expect(february.previousRange?.end == moment(2024, 2, 1))
    #expect(february.difference(.recorded) == nil)
    #expect(february.totals.coverage == 1)
    #expect(february.totals.recorded == 29 * 86400)
    let march = TimeAnalysis(ledger, period: .month, at: now)
    #expect(march.previousRange == nil)
    #expect(march.buckets.count == 31)
    let year = TimeAnalysis(ledger, period: .year, at: now)
    #expect(year.buckets.count == 12 && year.days.count == 366)
    #expect(year.buckets[1].totals.recorded == 29 * 86400)
    #expect(year.buckets.filter(\.future).count == 9)
    #expect(year.previousRange?.end == moment(2023, 3, 31, 10))
    let leap = moment(2024, 2, 29, 10)
    #expect(TimeAnalysis(Ledger([], now: leap, calendar: local), period: .year, at: leap).previousRange == nil)
    let empty = TimeAnalysis(Ledger([], now: moment(2026, 12, 28), calendar: local), period: .week, at: now.addingTimeInterval(1e10))
    #expect(empty.totals.coverage == nil && empty.totals.fraction(.work) == nil)
    #expect(empty.difference(.workAndCommute) == nil)
    #expect(empty.range.start == moment(2026, 12, 28))
    #expect(empty.totals.ranked.isEmpty)
}

@Test func hourlyBucketsRespectDST() {
    var ny = Calendar(identifier: .gregorian)
    ny.timeZone = TimeZone(identifier: "America/New_York")!
    for (m, d, count) in [(3, 8, 23), (11, 1, 25)] {
        let date = moment(2026, m, d, cal: ny)
        let ledger = Ledger([Entry(.change(.sleep, note: ""), at: date)],
                            now: moment(2026, m, d + 1, cal: ny), calendar: ny)
        let report = TimeAnalysis(ledger, period: .day, at: date)
        #expect(report.buckets.count == count)
        #expect(Set(report.buckets.map(\.id)).count == count)
        #expect(report.buckets.allSatisfy { $0.totals[.sleep] == 3600 })
        #expect(report.totals.recorded == Double(count * 3600))
    }
    let missingHour = moment(2026, 3, 9, 2, 30, cal: ny)
    let ledger = Ledger([], now: missingHour, calendar: ny)
    #expect(TimeAnalysis(ledger, period: .day, at: missingHour).previousRange == nil)
}

@Test func activeDayAndSegmentAveragesExcludeGaps() {
    let midnight = moment(2026, 12, 30)
    func t(_ minutes: Int) -> Date { midnight.addingTimeInterval(Double(minutes * 60)) }
    let entries = [
        Entry(.change(.work, note: "会议"), at: t(-240)),
        Entry(.change(.work, note: "复盘"), at: t(-90)),
        Entry(.change(.commute, note: "下班"), at: t(-15)),
        Entry(.change(.commute, note: ""), at: t(5)),
        Entry(.change(.life, note: "家务"), at: t(27)),
        Entry(.change(.commute, note: "上班"), at: t(450)),
        Entry(.change(.work, note: ""), at: t(480)),
        Entry(.change(.untracked, note: ""), at: t(600))
    ]
    let ledger = Ledger(entries, now: t(780), calendar: local)
    let week = TimeAnalysis(ledger, period: .week, at: midnight)
    let work = week.pattern(for: .work)
    #expect(work.activeDays == 2 && work.segments == 2)
    #expect(work.perActiveDay == 345 * 30.0)
    #expect(work.longest?.duration == 225 * 60.0)
    let trips = week.pattern(for: .commute)
    #expect(trips.segments == 2 && trips.activeDays == 2)
    #expect(trips.perSegment == 36 * 60.0)
    #expect(trips.longest == DateInterval(start: t(-15), end: t(27)))
    #expect(week.peak(for: .workAndCommute)?.duration == 240 * 60.0)
    #expect(week.peak(for: .category(.commute))?.day == midnight)
    #expect(week.pattern(for: .sleep).perSegment == nil)
    #expect(week.pattern(for: .sleep).perActiveDay == nil)
    #expect(week.peak(for: .category(.sleep)) == nil)
    #expect(TimeAnalysis(ledger, period: .day, at: midnight).pattern(for: .commute).longest?.duration == 30 * 60.0)
}

@Test func chartsRespectReviewEditsAndUndo() {
    let t = moment(2026, 12, 29, 0)
    func at(_ min: Int) -> Date { t.addingTimeInterval(Double(min * 60)) }
    let switches = [Entry(.change(.work, note: "项目"), at: at(-40)), Entry(.change(.life, note: "项目"), at: at(70))]
    let edges = [Entry(.boundary(.leaveOffice), at: at(-20)), Entry(.boundary(.enterHome), at: at(25))]
    func report(_ entries: [Entry], _ period: ReportPeriod) -> TimeAnalysis {
        TimeAnalysis(Ledger(switches + edges + entries, now: at(90), calendar: local), period: period, at: at(90))
    }
    let edit = Entry(.edit([Span(.commute, from: at(-20), to: at(25))], suggestion: "ok"), at: at(80))
    let undo = Entry(.undo(edit.id), at: at(87))
    for period in ReportPeriod.allCases {
        let before = report([], period)
        let after = report([edit], period)
        #expect(before.totals[.commute] == 0)
        #expect(after.totals[.commute] == (period == .day ? 25 : 45) * 60)
        #expect(after.tags.count == 2)
        #expect(after.totals.recorded == before.totals.recorded)
        #expect(after.totals.values == after.buckets.reduce(into: [Activity: TimeInterval]()) { sum, bucket in
            for (a, d) in bucket.totals.values { sum[a, default: 0] += d }
        })
        #expect(report([edit, undo], period).totals.values == before.totals.values)
        if period == .day {
            #expect(after.buckets[0].totals[.commute] == 1500)
            #expect(after.buckets[0].totals[.work] == 2100)
            #expect(after.buckets[1].totals[.life] == 1200)
            #expect(after.buckets[2].future)
        }
    }
}
