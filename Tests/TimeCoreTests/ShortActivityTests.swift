import Foundation
import Testing
@testable import TimeCore

private let zone: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}()
private let morning = zone.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 8))!
private func t(_ seconds: Double) -> Date { morning.addingTimeInterval(seconds) }
private func tap(_ at: Double, _ kind: Activity, _ note: String = "", _ source: Device = .mac) -> Entry {
    Entry(.change(kind, note: note), at: t(at), source: source)
}
private func ledger(_ rows: [Entry], _ until: Double = 3600) -> Ledger {
    Ledger(rows, now: t(until), calendar: zone)
}

@Test func strictFiveMinuteBoundaryIncludesMillisecondPrecision() {
    for duration in [0.001, 59.999, 180, 299.999, 300, 300.001, 360] {
        let start = 1200.017
        let row = ledger([tap(0, .work, "研发"), tap(start, .commute, "误点", .phone),
                          tap(start + duration, .meal, "", .shortcut)])
        let report = row.day(morning)
        #expect(abs(report[.commute] - (duration < 300 ? 0 : duration)) < 0.00001)
        #expect(abs(report[.work] - (duration < 300 ? start + duration : start)) < 0.00001)
        #expect(report.recorded == 3600)
        #expect(row.shortActivityMerges.count == (duration < 300 ? 1 : 0))
        #expect(row.entries.count == 3)
        #expect(row.current.activity == .meal)
    }
}

@Test func timerIsLiveUntilClosedAndReturnsToItsOriginalStart() {
    let rows = [tap(0, .work, "会议"), tap(1200, .commute)]
    let live = ledger(rows, 1379)
    #expect(live.current.activity == .commute && live.current.start == t(1200))
    #expect(live.day(morning)[.commute] == 179)
    #expect(live.shortActivityMerges.isEmpty)
    let back = tap(1380, .work, "会议", .phone)
    for time in [1380.0, 1380.001, 1800] {
        let after = ledger(rows + [back], time)
        #expect(after.current.start == t(0))
        #expect(after.intervals(from: t(0), to: t(time)) == [Span(.work, from: t(0), to: t(time).toMilliseconds, note: "会议")])
    }
    let undo = ledger(rows + [back, Entry(.undo(back.id), at: t(1390))], 1400)
    #expect(undo.current.activity == .commute && undo.day(morning)[.commute] == 200)
    #expect(undo.shortActivityMerges.isEmpty)
}

@Test func aChainOfTapsInheritsOneNoteAndKeepsTheOriginalEvents() throws {
    let rows = [tap(0, .work, "研发"), tap(1200, .exercise, "跑步", .phone),
                tap(1380, .meal, "早餐", .shortcut), tap(1560, .life, "", .mac), tap(1690, .study)]
    let result = ledger(Array(rows.reversed()) + [rows[1]])
    #expect(result.entries == rows)
    #expect(result.shortActivityMerges.map(\.into) == [.work, .work, .work])
    #expect(result.intervals(from: morning, to: t(3600)) ==
            [Span(.work, from: morning, to: t(1690), note: "研发"), Span(.study, from: t(1690), to: t(3600))])
    #expect(result.intervals(from: t(1390), to: t(1391)) == [Span(.work, from: t(1390), to: t(1391), note: "研发")])
    let bytes = try Transfer(entries: result.entries).data()
    let copy = try Transfer(data: bytes)
    #expect(copy.entries == rows)
    #expect(ledger(copy.entries).day(morning).spans == result.day(morning).spans)
}

@Test func pausesAndTheFirstRecordedActivityAreNotFilledWithGuessedTime() {
    let result = ledger([tap(0, .work), tap(60, .study), tap(600, .untracked),
                         tap(690, .life), tap(750, .sleep), tap(1200, .meal), tap(1260, .untracked)])
    let day = result.day(morning)
    #expect(day[.work] == 60 && day[.life] == 60)
    #expect(day[.meal] == 0 && day[.sleep] == 510)
    #expect(day.recorded == 1170)
    #expect(day[.untracked] == 8 * 3600 + 90 + 2340)
    #expect(result.shortActivityMerges.map(\.activity) == [.meal])
}

@Test func wholeRunsAreDecidedBeforeMidnightNewYearAndChartClipping() {
    let midnight = zone.date(from: DateComponents(year: 2027, month: 1, day: 1))!
    func around(_ minutes: Int) -> Date { midnight.addingTimeInterval(Double(minutes * 60)) }
    for length in [4, 5, 8] {
        let events = [Entry(.change(.work, note: "值班"), at: around(-60)),
                      Entry(.change(.commute, note: "下班"), at: around(-2)),
                      Entry(.change(.sleep, note: ""), at: around(length - 2))]
        let book = Ledger(events, now: around(30), calendar: zone)
        let yesterday = book.day(around(-1)), today = book.day(around(1))
        #expect(yesterday[.commute] == (length < 5 ? 0 : 120))
        #expect(today[.commute] == (length < 5 ? 0 : Double(length - 2) * 60))
        #expect(yesterday.recorded == 3600 && today.recorded == 1800)
        let years = [around(-1), around(1)].map { TimeAnalysis(book, period: .year, at: $0) }
        #expect(years[0].totals[.commute] + years[1].totals[.commute] == (length < 5 ? 0 : Double(length * 60)))
    }
}

@Test func tagChangesDoNotSplitOneLongActivityIntoShortOnes() {
    let result = ledger([tap(0, .life), tap(600, .work, "会议"), tap(780, .work, "研发"), tap(900, .meal)])
    let report = TimeAnalysis(result, period: .day, at: morning)
    #expect(report.totals[.work] == 300)
    #expect(report.tags.map(\.duration).sorted() == [120, 180])
    #expect(report.pattern(for: .work).segments == 1)
    #expect(result.shortActivityMerges.isEmpty)
}

@Test func shortManualEditsAndRevisionsApplyBeforeTheRule() throws {
    let original = tap(0, .work, "产品")
    let short = Entry(.edit([Span(.exercise, from: t(600), to: t(840), note: "跑步")], suggestion: nil), at: t(840))
    for now in [840.0, 900, 3600] {
        let result = ledger([original, short], now)
        #expect(result.current.start == morning)
        #expect(result.day(morning)[.exercise] == 0)
        #expect(result.day(morning)[.work] == now)
        #expect(result.shortActivityMerges.first?.into == .work)
    }
    let longer = Entry(.edit([Span(.exercise, from: t(840), to: t(900), note: "跑步")], suggestion: nil), at: t(920))
    let edited = ledger([original, short, longer])
    #expect(edited.day(morning)[.exercise] == 300)
    #expect(edited.current.start == t(900))
    let span = try #require(edited.day(morning).spans.first { $0.activity == .exercise })
    let parts = try edited.revision(of: span, to: Span(.exercise, from: t(601), to: t(900)))
    let shortened = Entry(.edit(parts, suggestion: nil), at: t(1200))
    #expect(ledger([original, short, longer, shortened]).day(morning)[.exercise] == 0)
    let undo = Entry(.undo(shortened.id), at: t(1300))
    #expect(ledger([undo, longer, short, original, shortened]).day(morning).spans == edited.day(morning).spans)
}

@Test func confirmedShortTripRetainsArrivalAndCanBeUndone() throws {
    let original = [tap(0, .work), Entry(.boundary(.leaveOffice), at: t(600), source: .phone),
                    Entry(.boundary(.enterHome), at: t(780), source: .phone)]
    let before = ledger(original)
    let trip = try #require(before.pending.first)
    let parts = try Journey.pieces(start: trip.start, end: trip.end)
    let confirmed = Entry(.edit(parts, suggestion: trip.id, after: trip.afterArrival), at: t(900), source: .phone)
    let after = ledger(original + [confirmed])
    #expect(after.pending.isEmpty && after.day(morning)[.commute] == 0)
    #expect(after.day(morning)[.work] == 780 && after.current.activity == .life)
    #expect(after.current.start == trip.end)
    #expect(after.shortActivityMerges.first?.activity == .commute)
    let undone = ledger(original + [confirmed, Entry(.undo(confirmed.id), at: t(920))])
    #expect(undone.pending == before.pending && undone.day(morning).spans == before.day(morning).spans)
}

@Test func shortErrandsFoldIntoTheEarlierCommuteLeg() throws {
    for stop in [240.0, 300] {
        let parts = try Journey.pieces(start: t(600), end: t(2400),
            stop: DateInterval(start: t(1200), duration: stop), note: "下班")
        let result = ledger([tap(0, .work), Entry(.edit(parts, suggestion: "trip", after: .life), at: t(2700))])
        let day = result.day(morning)
        #expect(day[.commute] == (stop == 240 ? 1800 : 1500))
        #expect(day.spans.filter { $0.activity == .commute }.count == (stop == 240 ? 1 : 2))
        #expect(day.spans.contains { $0.note == "中途办事" } == (stop == 300))
        #expect(day.recorded == 3600)
    }
}

@Test func delayedEventsCanChangeTheResultWithoutMutatingTheOriginalLog() {
    let rows = [tap(0, .work), tap(1500, .commute, "", .shortcut), tap(1680, .life)]
    let first = ledger(rows)
    #expect(first.day(morning)[.commute] == 0)
    let delayed = tap(1320, .commute, "", .phone)
    let full = ledger(rows + [delayed])
    #expect(full.day(morning)[.commute] == 360)
    #expect(full.entries.count == 4)
    #expect(full.shortActivityMerges.isEmpty)
    #expect(ledger([delayed] + rows).day(morning).spans == full.day(morning).spans)
}

@Test func chartsExportAndShortcutSummaryAllUseTheSameMergedHistory() {
    let book = ledger([tap(0, .work, "会议"), tap(1800, .meal, "误点"), tap(1980, .study)])
    let day = book.day(morning)
    for period in ReportPeriod.allCases {
        let report = TimeAnalysis(book, period: period, at: morning)
        #expect(report.totals[.work] == 1980)
        #expect(report.totals[.meal] == 0)
        #expect(report.buckets.reduce(0) { $0 + $1.totals[.work] } == 1980)
        #expect(report.tags.map(\.duration) == [1980])
    }
    let exported = book.csv(days: [day])
    #expect(exported.contains("1980,\"工作\",\"会议\"") && !exported.contains("误点"))
    let text = DriveExchange.todayText(ledger: book, check: nil)
    #expect(text.contains("工作    33分钟") && !text.contains("用餐"))
}

@Test func previewMatchesSavedResultAndDoesNotHideAnExtensionOrFirstActivity() throws {
    let draft = EditWindow(start: t(600), end: t(780))
    let book = ledger([tap(0, .work)])
    let impact = try #require(draft.shortActivityImpact(in: book, activity: .meal))
    #expect(impact.credited == 0)
    #expect(impact.merges.first?.into == .work)
    let actual = ledger(book.entries + [Entry(.edit([Span(.meal, from: t(600), to: t(780))], suggestion: nil), at: t(3500))])
    #expect(impact.merges == actual.shortActivityMerges)
    #expect(draft.shortActivityImpact(in: ledger([]), activity: .meal) == nil)
    #expect(draft.shortActivityImpact(in: ledger([tap(0, .work), tap(780, .meal)]), activity: .meal) == nil)
    #expect(draft.shortActivityImpact(in: book, activity: .untracked) == nil)
    #expect(book.entries.count == 1 && book.shortActivityMerges.isEmpty)
}

@Test func previewOfShortErrandCreditsTheWholeJourney() throws {
    let book = ledger([tap(0, .work), Entry(.boundary(.leaveOffice), at: t(600)),
                       Entry(.boundary(.enterHome), at: t(2400))])
    let trip = try #require(book.pending.first)
    var draft = EditWindow(start: trip.start, end: trip.end)
    draft.hasStop = true
    draft.stopStart = t(1200)
    draft.stopEnd = t(1380)
    let forecast = try #require(draft.shortActivityImpact(in: book, activity: .commute, journey: trip, after: .life))
    #expect(forecast.credited == 1800)
    #expect(forecast.merges.map(\.into) == [.commute])
    draft.stopEnd = t(1500)
    #expect(draft.shortActivityImpact(in: book, activity: .commute, journey: trip, after: .life) == nil)
}

@Test func manualBlankBeforeTheFirstActivityDoesNotSplitTheLeadingGap() {
    let gap = Entry(.edit([Span(.untracked, from: t(60), to: t(90))], suggestion: nil), at: t(180))
    let book = ledger([gap, tap(600, .work)])
    let parts = book.day(morning).spans
    #expect(parts.count == 2)
    #expect(parts.first == Span(.untracked, from: zone.startOfDay(for: morning), to: t(600)))
    #expect(book.shortActivityMerges.isEmpty)
}

@Test func clockJumpUsesElapsedTime() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    let beforeJump = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 58)))
    let afterJump = beforeJump.addingTimeInterval(240)
    #expect(calendar.component(.hour, from: afterJump) == 3)
    let start = beforeJump.addingTimeInterval(-3600)
    let book = Ledger([Entry(.change(.work, note: "值班"), at: start),
                       Entry(.change(.meal, note: ""), at: beforeJump),
                       Entry(.change(.life, note: ""), at: afterJump)],
                      now: afterJump.addingTimeInterval(600), calendar: calendar)
    #expect(book.day(start)[.work] == 3840)
    #expect(book.day(start)[.meal] == 0)
    #expect(book.shortActivityMerges.first?.duration == 240)
}
