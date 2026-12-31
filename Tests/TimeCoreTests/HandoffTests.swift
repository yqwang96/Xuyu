import Foundation
import Testing
@testable import TimeCore

private let cal: Calendar = {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return value
}()
private let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 29))!
private func at(_ h: Int, _ m: Int = 0) -> Date { day.addingTimeInterval(Double(h * 3600 + m * 60)) }
private func tap(_ device: Device, _ activity: Activity, _ start: Date, tag: String = "") -> Entry {
    Entry(.change(activity, note: tag), at: start, source: device)
}
private func patch(_ device: Device, _ activity: Activity, _ start: Date, _ end: Date, saved: Date) -> Entry {
    Entry(.edit([Span(activity, from: start, to: end)], suggestion: nil), at: saved, source: device)
}
private func book(_ entries: [Entry], now: Date = at(20)) -> Ledger {
    Ledger(entries, now: now, calendar: cal)
}
private func directions() -> [(Device, Device)] { [(.mac, .phone), (.phone, .mac), (.mac, .shortcut)] }

@Test func handoffSleepingDeviceNeverReassertsItsOldTimer() throws {
    for (first, second) in directions() {
        let a = tap(first, .work, at(9)), b = tap(second, .commute, at(18, 5)), c = tap(second, .life, at(18, 50))
        var sleeping = Archive(), awake = Archive()
        try sleeping.merge([a], local: true)
        try awake.merge([b, c], local: true)
        #expect(book(sleeping.entries).current.activity == .work)
        #expect(book(awake.entries).current.activity == .life)
        try sleeping.merge(awake.entries)
        try awake.merge(sleeping.entries)
        #expect(try sleeping.merge([a, b, c]) == 0)
        #expect(sleeping.entries == awake.entries)
        for ledger in [book(sleeping.entries), book(awake.entries), book([c, a, b, a])] {
            #expect(ledger.current.source == second && ledger.current.start == at(18, 50))
            #expect(ledger.intervals(from: at(9), to: at(20)) == [
                Span(.work, from: at(9), to: at(18, 5)),
                Span(.commute, from: at(18, 5), to: at(18, 50)),
                Span(.life, from: at(18, 50), to: at(20))])
            #expect(ledger.day(day).recorded == 11 * 3600)
            #expect(ledger.reviewCount == 0)
        }
        let back = tap(first, .work, at(19, 10))
        let reconnected = book([back, a, c, b])
        #expect(reconnected.current.start == at(19, 10))
        #expect(reconnected.day(day)[.commute] == 2700)
    }
}

@Test func handoffOfflineEditsUseStartNotSaveOrDeliveryOrder() {
    for (first, second) in directions().prefix(2) {
        for saved in [at(12, 15), at(17)] {
            let a = patch(first, .work, at(9), at(12), saved: saved)
            let b = patch(second, .commute, at(10, 30), at(11), saved: at(14))
            for entries in [[a, b], [b, a, b]] {
                let ledger = book(entries)
                #expect(ledger.intervals(from: at(9), to: at(12)) == [
                    Span(.work, from: at(9), to: at(10, 30)),
                    Span(.commute, from: at(10, 30), to: at(11)),
                    Span(.untracked, from: at(11), to: at(12))])
                #expect(ledger.day(day)[.work] == 5400)
                #expect(ledger.day(day)[.commute] == 1800)
                #expect(ledger.reviewCount == 0)
            }
            let undo = Entry(.undo(b.id), at: at(19), source: second)
            #expect(book([b, undo, a]).day(day)[.work] == 10800)
        }
    }
}

@Test func handoffOfflineEditCannotCoverAnUnseenTapOrPause() {
    for (first, second) in directions() {
        let a = patch(first, .work, at(9), at(12), saved: at(16))
        for kind in [Activity.commute, .untracked] {
            let b = tap(second, kind, at(10, 30))
            let result = book([a, b])
            #expect(result.day(day)[.work] == 5400)
            #expect(result.current.activity == kind)
            if kind == .commute { #expect(result.current.start == at(10, 30)) }
            #expect(result.intervals(from: at(10, 30), to: at(20)) == [Span(kind, from: at(10, 30), to: at(20))])
        }
    }
}

@Test func handoffEarlierTimerDoesNotRestartAfterIndependentBoundedActivity() {
    for (first, second) in directions().prefix(2) {
        let a = tap(first, .work, at(9))
        let b = patch(second, .commute, at(10, 30), at(11), saved: at(14))
        let result = book([b, a])
        #expect(result.current.activity == .untracked)
        #expect(result.day(day)[.work] == 5400 && result.day(day)[.commute] == 1800)
        let c = tap(first, .work, at(12))
        let returnTrip = book([c, b, a])
        #expect(returnTrip.current.start == at(12))
        #expect(returnTrip.intervals(from: at(11), to: at(12)) == [Span(.untracked, from: at(11), to: at(12))])
    }
}

@Test func handoffCorrectingVisibleHistoryOnlyChangesTheChosenInterval() throws {
    for (first, second) in directions().prefix(2) {
        let started = tap(first, .work, at(9), tag: "项目")
        let lunch = Span(.meal, from: at(12), to: at(12, 30))
        let saved = Entry(.edit([lunch], suggestion: nil), at: at(14), source: second, observing: [started])
        let history = try Transfer(data: Transfer(entries: [saved, started]).data()).entries
        let result = book(history)
        #expect(result.day(day)[.meal] == 1800)
        #expect(result.current.start == lunch.end && result.current.activity == .work)
        #expect(result.current.note == "项目")
        #expect(result.handoffs.isEmpty)
        let replacement = Span(.study, from: at(11, 45), to: at(12, 45))
        let revision = Entry(.edit([replacement], suggestion: nil), at: at(16), source: first, observing: history)
        #expect(book([saved, revision, started]).intervals(from: replacement.start, to: replacement.end) == [replacement])
        // The original edit could not have seen this late switch, even if
        // it came from the same device as the old work timer.
        let late = tap(first, .exercise, at(12, 12))
        let amended = book([late] + history)
        #expect(amended.current.start == late.timestamp)
        #expect(amended.day(day)[.meal] == 720)
        #expect(amended.handoffs.last?.originalEnd == lunch.end)
        #expect(amended.handoffs.last?.time == late.timestamp)
    }
}

@Test func handoffEndOfOldTripCannotRestartTimerInsideAFollowingActivity() throws {
    let old = tap(.mac, .work, at(9))
    let legs = try Journey.pieces(start: at(18), end: at(19),
                                  stop: DateInterval(start: at(18, 20), end: at(18, 30)))
    let trip = Entry(.edit(legs, suggestion: "home", after: .life), at: at(19, 40), source: .phone, observing: [old])
    let newer = tap(.mac, .meal, at(18, 15))
    for items in [[old, trip, newer], [newer, trip, old], [trip, old, newer, trip]] {
        let row = book(items)
        #expect(row.day(day)[.commute] == 900 && row.day(day)[.life] == 0)
        #expect(row.current.activity == .meal && row.current.start == newer.timestamp)
        #expect(row.reviewCount == 0)
        #expect(row.entries.count == 3)
    }
    let back = book([old, trip, newer, Entry(.undo(newer.id), at: at(19, 50))])
    #expect(back.current.activity == .life && back.current.start == at(19))
    #expect(back.day(day)[.commute] == 3000)
}

@Test func handoffShortRuleRunsAfterTruncationAndBeforeCalendarClipping() {
    let start = tap(.mac, .work, at(22))
    let interrupted = patch(.mac, .commute, at(23, 58), at(25), saved: at(26))
    for minutes in [4, 5, 7] {
        let next = tap(.phone, .life, at(23, 58 + minutes))
        let row = book([next, start, interrupted], now: at(27))
        let a = row.day(at(23)), b = row.day(at(25))
        #expect(a[.commute] + b[.commute] == (minutes == 4 ? 0 : Double(60 * minutes)))
        #expect(a.recorded + b.recorded == 5 * 3600)
        #expect(row.current.start == next.timestamp)
        #expect(row.shortActivityMerges.count == (minutes < 5 ? 1 : 0))
        #expect(row.handoffs.last?.originalEnd == at(25))
        #expect(row.handoffs.last?.time == next.timestamp)
        for period in [ReportPeriod.week, .month, .year] {
            let report = TimeAnalysis(row, period: period, at: at(23))
            #expect(report.totals[.commute] == a[.commute] + b[.commute])
        }
    }
}

@Test func handoffSameInstantAndAdjacentIntervalsAreDeterministic() {
    let mac = Entry(.change(.work, note: ""), at: at(8), source: .mac, id: "mac-1")
    let phone = Entry(.change(.commute, note: ""), at: at(8), source: .phone, id: "phone-2")
    let shortcut = Entry(.change(.sleep, note: ""), at: at(8), source: .shortcut, id: "zz")
    for items in [[mac, phone, shortcut], [phone, shortcut, mac], [shortcut, phone, mac]] {
        let row = book(items)
        #expect(row.current.activity == .commute && row.current.start == at(8))
        #expect(row.day(day)[.commute] == 12 * 3600 && row.day(day).recorded == 12 * 3600)
        #expect(row.shortActivityMerges.isEmpty)
    }
    let early = patch(.mac, .meal, at(9), at(12), saved: at(12, 10))
    let late = patch(.phone, .commute, at(9), at(10), saved: at(13))
    let right = patch(.mac, .study, at(10), at(11), saved: at(11))
    for batch in [[early, late, right], [late, early, right]] {
        let row = book(batch)
        #expect(row.day(day)[.meal] == 0)
        #expect(row.day(day)[.commute] == 3600 && row.day(day)[.study] == 3600)
        #expect(row.day(day).recorded == 7200)
    }
}

@Test func handoffEveryDeliveryOrderConvergesThroughChainAndReopen() throws {
    let work = patch(.mac, .work, at(9), at(13), saved: at(16))
    let ride = patch(.phone, .commute, at(9, 50), at(12), saved: at(13))
    let study = patch(.mac, .study, at(10, 30), at(11, 30), saved: at(12))
    let last = tap(.phone, .meal, at(11))
    let set = [work, ride, study, last]
    let expected = [Span(.work, from: at(9), to: at(9, 50)),
                    Span(.commute, from: at(9, 50), to: at(10, 30)),
                    Span(.study, from: at(10, 30), to: at(11)),
                    Span(.meal, from: at(11), to: at(20))]
    func sequences(_ rest: [Entry]) -> [[Entry]] {
        if rest.isEmpty { return [[]] }
        return rest.flatMap { head in sequences(rest.filter { $0 != head }).map { [head] + $0 } }
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Xuyu-ordered-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let all = sequences(set)
    #expect(all.count == 24)
    for (number, events) in all.enumerated() {
        let root = folder.appendingPathComponent(String(number))
        var disk = try Journal(directory: root)
        for item in events { try disk.append([item, item], local: item.source == .mac) }
        let stored = try Journal(directory: root).archive
        let row = book(stored.entries)
        #expect(row.intervals(from: at(9), to: at(20)) == expected)
        #expect(row.entries.count == 4 && stored.owned.count == 2)
        #expect(row.handoffs.map(\.time) == [at(9, 50), at(10, 30), at(11)])
        #expect(row.csv(days: [row.day(day)]).contains("2400,\"通勤\""))
    }
}

@Test func handoffMetadataSurvivesOldCopiesAndRejectsConflictingIDsAtomically() throws {
    let base = tap(.mac, .work, at(9))
    let slice = Span(.life, from: at(12), to: at(12, 30))
    let edit = Entry.Action.edit([slice], suggestion: nil)
    let enriched = Entry(edit, at: at(14), source: .phone, id: "e", observing: [base])
    let sparse = Entry(edit, at: at(14), source: .phone, id: "e")
    let invalid = Entry(.change(.leisure, note: ""), at: at(14), source: .phone, id: "e")
    let altered = Entry(edit, at: at(14), source: .phone, id: "e", observing: [tap(.mac, .study, at(11))])
    var old = Archive(), newer = Archive()
    try old.merge([sparse, base])
    try newer.merge([base, enriched])
    #expect(throws: LedgerError.self) { try old.merge([enriched, invalid]) }
    #expect(old.entries.last == sparse)
    try old.merge([enriched])
    #expect(try newer.merge([sparse]) == 0)
    #expect(throws: LedgerError.self) { try newer.merge([altered]) }
    #expect(old.entries == newer.entries)
    #expect(book(old.entries).current.start == at(12, 30))
    #expect(try Transfer(data: Transfer(entries: old.entries).data()).entries == newer.entries)
    let legacy = try Codec.decode(Entry.self, from: Codec.encode(sparse))
    #expect(legacy.context == nil)
}

@Test func handoffNewArrivalDuringEditingIsNotTreatedAsAnObservedCorrection() {
    let known = tap(.mac, .work, at(9))
    let unseen = tap(.mac, .study, at(10, 30))
    let commute = Span(.commute, from: at(10), to: at(11))
    let request = Entry.Action.edit([commute], suggestion: nil)
    let openedBeforeSync = Entry(request, at: at(14), source: .phone, observing: [known])
    let openedAfterSync = Entry(request, at: at(14), source: .phone, observing: [known, unseen])
    let before = book([known, unseen, openedBeforeSync])
    let after = book([known, unseen, openedAfterSync])
    #expect(before.current.start == at(10, 30) && after.current.start == at(11))
    #expect(before.day(day)[.commute] == 1800 && after.day(day)[.commute] == 3600)
    #expect(before.handoffs.count == 1 && after.handoffs.isEmpty)
}

@Test func handoffResizedIntervalUsesChosenStartInsteadOfAutomaticNeighbourFills() throws {
    let base = patch(.mac, .work, at(9), at(12), saved: at(13))
    let original = Span(.work, from: at(9), to: at(12))
    let actual = Span(.work, from: at(10), to: at(11))
    let parts = try book([base]).revision(of: original, to: actual)
    let resized = Entry(.edit(parts, suggestion: nil), at: at(14), source: .mac,
                        observing: [base], selectedPart: parts.firstIndex(of: actual))
    try resized.validate()
    let earlier = tap(.phone, .commute, at(9, 30))
    let later = tap(.phone, .meal, at(10, 30))
    #expect(book([base, resized, earlier]).intervals(from: at(9), to: at(12)) == [
        Span(.untracked, from: at(9), to: at(9, 30)),
        Span(.commute, from: at(9, 30), to: at(10)),
        actual, Span(.untracked, from: at(11), to: at(12))])
    #expect(book([base, resized, later]).intervals(from: at(9), to: at(12)) == [
        Span(.untracked, from: at(9), to: at(10)),
        Span(.work, from: at(10), to: at(10, 30)),
        Span(.meal, from: at(10, 30), to: at(12))])
    let broken = Entry(.edit(parts, suggestion: nil), at: at(15), selectedPart: parts.count)
    #expect(throws: LedgerError.self) { try broken.validate() }
}

@Test func handoffUnrelatedEditPiecesDoNotClaimTheTimeBetweenThem() throws {
    let morning = Span(.work, from: at(9), to: at(10))
    let evening = Span(.study, from: at(18), to: at(19))
    let both = Entry(.edit([morning, evening], suggestion: nil), at: at(20), source: .mac)
    let lunch = tap(.phone, .meal, at(12))
    let pause = tap(.phone, .untracked, at(13))
    let row = book([both, pause, lunch])
    #expect(row.day(day)[.work] == 3600 && row.day(day)[.study] == 3600)
    #expect(row.day(day)[.meal] == 3600 && row.day(day).recorded == 10800)
    #expect(row.handoffs.isEmpty)
}

@Test func handoffOfflineFoldersPreserveBothSourcesAndExplicitFollowup() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Xuyu-offline-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let shared = dir.appendingPathComponent("Xuyu")
    try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
    var mac = try Journal(directory: dir.appendingPathComponent("mac"))
    var phone = try Journal(directory: dir.appendingPathComponent("phone"))
    func exchange(_ journal: inout Journal, publish: Bool = false) throws -> ExchangeResult {
        let result = try DriveExchange.run(directory: shared, local: journal.archive, now: at(20), publishToday: publish)
        #expect(result.warnings.isEmpty)
        try journal.append(result.received, local: false)
        return result
    }
    let work = patch(.mac, .work, at(9), at(12), saved: at(17))
    let trip = patch(.phone, .commute, at(10, 30), at(11), saved: at(15))
    try mac.append([work, tap(.mac, .work, at(13))], local: true)
    try phone.append([trip], local: true)
    _ = try exchange(&phone)
    _ = try exchange(&mac, publish: true)
    _ = try exchange(&phone)
    #expect(mac.archive.entries == phone.archive.entries)
    #expect(book(mac.archive.entries).day(day)[.work] == 8.5 * 3600)
    let offSite = Span(.study, from: at(14), to: at(14, 15))
    let corrected = Entry(.edit([offSite], suggestion: nil), at: at(18), source: .phone, observing: phone.archive.entries)
    try phone.append([corrected], local: true)
    _ = try exchange(&phone)
    _ = try exchange(&mac, publish: true)
    let expected = book(phone.archive.entries)
    #expect(book(mac.archive.entries).current == expected.current)
    #expect(expected.current.activity == .work && expected.current.start == offSite.end)
    #expect(expected.day(day)[.work] == 8.25 * 3600)
    #expect(try exchange(&phone).sent == 0 && mac.archive.entries == phone.archive.entries)
    #expect(try exchange(&mac).received.isEmpty)
    #expect(mac.archive.entries.count == 4 && mac.archive.owned.count == 2 && phone.archive.owned.count == 2)
    let restored = try Journal(directory: dir.appendingPathComponent("mac"))
    #expect(book(restored.archive.entries).day(day).spans == expected.day(day).spans)
    #expect(book(restored.archive.entries).handoffs == expected.handoffs)
}

@Test func handoffMidnightDelayAndClockTiesNeverCreateTwoTimers() {
    let leaving = tap(.phone, .commute, at(23, 45))
    let arrived = tap(.mac, .work, at(24, 15))
    let later = tap(.phone, .life, at(24, 45))
    let before = book([leaving, later, arrived], now: at(24, 14))
    #expect(before.current.start == leaving.timestamp && before.current.activity == .commute)
    let exact = book([leaving, later, arrived], now: at(24, 15))
    #expect(exact.current.activity == .work && exact.current.start == arrived.timestamp)
    #expect(exact.day(day)[.commute] == 900 && exact.day(at(24))[.commute] == 900)
    let history = book([arrived, leaving, later, arrived], now: at(25))
    #expect(history.current.start == later.timestamp && history.handoffs.count == 2)
    #expect(history.day(at(24)).recorded == 3600)
    #expect(history.day(at(24))[.work] == 1800 && history.day(at(24))[.life] == 900)
    #expect(history.day(day).recorded == 900)
}
