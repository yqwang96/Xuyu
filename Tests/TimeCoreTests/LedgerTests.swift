import Foundation
import Testing
@testable import TimeCore

private let zone = TimeZone(identifier: "Asia/Shanghai")!
private let calendar: Calendar = {
    var cal = Calendar(identifier:.gregorian); cal.timeZone = zone
    return cal
}()
private let start = calendar.date(from: DateComponents(year: 2026,month: 12,day: 28))!
private func at(_ h: Int,_ m: Int = 0) -> Date { start.addingTimeInterval(Double(h*3600+m*60)) }
private func event(_ h: Int,_ m: Int,_ activity: Activity,device: Device = .mac) -> Entry {
    Entry(.change(activity,note:""),at: at(h,m),source: device)
}
private func temporary() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("xuyu-tests-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir,withIntermediateDirectories: true)
    return dir
}
private func book(_ rows: [Entry], _ now: Date = at(19,10)) -> Ledger {
    Ledger(rows,now: now,calendar: calendar)
}
private let sample = [event(0,0,.sleep),event(7,0,.life),event(7,55,.commute),event(8,40,.work),
                      event(12,0,.meal),event(12,40,.exercise),event(13,10,.work),event(16,15,.life),
                      event(16,30,.work),event(18,50,.life,device:.phone)]
private let ride = [Entry(.boundary(.leaveOffice),at: at(18,5),source:.phone),
                    Entry(.boundary(.enterHome),at: at(18,50),source:.phone)]

@Test func missedCommuteAndStop() throws {
    let original = book(sample + ride)
    let day = original.day(start)
    #expect(day[.work] == 525 * 60)
    #expect(day[.commute] == 45 * 60)
    #expect(original.pending.count == 1)
    let hint = try #require(original.pending.first)
    let legs = try Journey.pieces(start: hint.start,end: hint.end,stop: DateInterval(start: at(18,20), end: at(18,30)))
    let change = Entry(.edit(legs,suggestion: hint.id),at:at(19))
    let reviewed = book(sample + ride + [change])
    #expect(reviewed.pending.isEmpty)
    let result = reviewed.day(start)
    #expect(result[.commute] == 80 * 60)
    #expect(result[.work] == 480 * 60)
    #expect(result[.life] == 100 * 60)
    #expect(result.workRelated == 560 * 60)
    #expect(result.recorded == day.recorded)
    #expect(reviewed.current == original.current)
    let revert = Entry(.undo(change.id),at:at(19,5))
    let reversed = book([revert] + ride + sample + [change])
    #expect(reversed.day(start).spans == day.spans)
    #expect(reversed.pending == [hint])
}

@Test func midnightDSTAndWeek() {
    let data = book([event(-2,0,.sleep),event(7,30,.work),event(8,30,.untracked)])
    #expect(data.day(at(-1))[.sleep] == 7200)
    #expect(data.day(start)[.sleep] == 7.5*3600)
    #expect(data.day(start)[.untracked] == (10*60+40)*60)
    #expect(data.day(at(24)).spans.isEmpty)
    #expect(data.week(containing: at(48)).first?.range.start == start)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    for (month,day,hours) in [(3,8,23),(11,1,25)] {
        let date = cal.date(from: DateComponents(year:2026,month:month,day:day))!
        let r = Ledger([Entry(.change(.sleep,note:""),at:date)],now:date.addingTimeInterval(26*3600),calendar:cal).day(date)
        #expect(r.recorded == Double(hours)*3600)
        #expect(r.range.duration == r.recorded)
        #expect(r.endLabel(r.spans[0],calendar: cal) == "24:00")
    }
}

@Test func safeLocationHints() throws {
    let hint = try #require(book(sample+ride).pending.first)
    let ignore = Entry(.dismiss(hint.id),at:at(19))
    #expect(book(sample+ride+[ignore]).pending.isEmpty)
    #expect(book(sample+ride+[ignore]).day(start).spans == book(sample).day(start).spans)
    #expect(book(sample+ride+[event(18,25,.meal)]).pending.isEmpty)
    #expect(book(sample+ride+[event(18,5,.commute)]).pending.isEmpty)
    #expect(book(sample+[ride[0],Entry(.boundary(.enterOffice),at:at(18,15))]).pending.isEmpty)
    #expect(book(sample+[ride[0],Entry(.boundary(.enterHome),at:at(18,6))]).pending.isEmpty)
    #expect(book([ride[0],Entry(.boundary(.enterHome),at:at(23))], at(24)).pending.isEmpty)
    #expect(book(sample+ride,at(24*8)).pending.isEmpty)
    let corrected = Entry(.edit([Span(.life,from:at(18,10),to:at(18,30))],suggestion:nil),at:at(19))
    #expect(book(sample+ride+[corrected]).pending.isEmpty)
    let late = book(sample+[ride[0],Entry(.boundary(.enterHome),at:at(18,52))])
    #expect(late.pending.first?.end == at(18,50))
    #expect(throws: LedgerError.self) {
        try Journey.pieces(start: at(18),end:at(19),stop:DateInterval(start:at(17),end:at(18,30)))
    }
}

@Test func sameMinuteOrderAndRecovery() throws {
    let r = at(10)
    let change = Entry(.change(.work,note:"产品"),at:r,source:.mac)
    let twin = Entry(.change(.commute,note:""),at:r,source:.shortcut)
    let last = Entry(.change(.meal,note:""),at:r.addingTimeInterval(8.754),source:.phone)
    let row = book([last,twin,change,last,change])
    #expect(row.entries.count == 3)
    #expect(abs(row.day(start)[.work] - 8.754) < 0.0001)
    #expect(row.day(start).spans == book([change,twin,last]).day(start).spans)
    #expect(book([event(9,0,.work),event(9,45,.work)]).current.start == at(9))
    #expect(book([event(23,0,.work)]).current.activity == .untracked)
    let folder = try temporary()
    defer { try? FileManager.default.removeItem(at:folder) }
    var disk = try Journal(directory:folder)
    try disk.append([last,twin,change],local:true)
    let reopened = try Journal(directory:folder)
    #expect(reopened.archive.entries == disk.archive.entries)
    let collision = Entry(.dismiss("a"),at:r,id:last.id)
    #expect(throws: LedgerError.self) { try disk.append([collision],local:false) }
    let invalid = Data("bad archive".utf8)
    try invalid.write(to: disk.file)
    #expect(throws: LedgerError.self) { try Journal(directory:folder) }
    #expect(try Data(contentsOf: disk.file) == invalid)
}

@Test func backfillRestartsCurrentAndDelayedTapsStayVisible() throws {
    let old = event(9,0,.work)
    let repeated = event(19,0,.work)
    let delayedPhone = event(18,5,.commute,device:.phone)
    let daily = book([old,repeated,delayedPhone])
    #expect(daily.current.start == at(19))
    #expect(daily.day(start)[.commute] == 55*60)
    let lunch = Entry(.edit([Span(.meal,from:at(12),to:at(13))],suggestion:nil),at:at(15))
    let corrected = book([old,lunch])
    #expect(corrected.current.start == at(13))
    #expect(corrected.current.activity == .work)
    let extra = Entry(.edit([Span(.work,from:at(12),to:at(13))],suggestion:nil),at:at(16))
    #expect(book([old,lunch,extra]).current.start == at(9))
}

@Test func editsAndFormulaEscaping() throws {
    let data = book(sample)
    let work = try #require(data.day(start).spans.first { $0.activity == .work })
    let edit = try data.revision(of:work,to:Span(.work,from:at(9),to:at(11,55),note:"=3+2"))
    let result = book(sample+[Entry(.edit(edit,suggestion:nil),at:at(19))])
    #expect(result.day(start)[.commute] == data.day(start)[.commute]+1200)
    #expect(result.day(start)[.meal] == data.day(start)[.meal]+300)
    #expect(result.csv(days:[result.day(start)]).contains("\"'=3+2\""))
    #expect(throws: LedgerError.self) { try Entry(.edit([Span(.life,from: at(12),to: at(19))],suggestion:nil),at:at(18)).validate() }
}

@Test func overlappingEditsAreConservative() throws {
    var records = sample
    for n in 1...120 {
        let m = (n * 83) % 1050
        let part = Span(Activity.allCases[n%Activity.allCases.count],from:at(0,m),to:at(0,m+57))
        records.append(Entry(.edit([part],suggestion:nil),at:at(18,40).addingTimeInterval(Double(n))))
        let report = book(records.reversed()).day(start)
        #expect(report.totals.values.reduce(0,+) == 1150*60)
        #expect(report.spans.first?.start == start && report.spans.last?.end == at(19,10))
        #expect(zip(report.spans,report.spans.dropFirst()).allSatisfy { $0.end == $1.start })
    }
}

@Test func driveWithTwoOfflineInstallationsAndShortcuts() throws {
    let dir = try temporary()
    defer { try? FileManager.default.removeItem(at:dir) }
    let cloud = dir.appendingPathComponent("Xuyu")
    try FileManager.default.createDirectory(at:cloud,withIntermediateDirectories:true)
    var mac = try Journal(directory:dir.appendingPathComponent("mac"))
    var phone = try Journal(directory:dir.appendingPathComponent("phone"))
    try mac.append([event(9,0,.work),event(19,0,.study)],local:true)
    try phone.append([event(18,5,.commute,device:.phone),event(18,50,.life,device:.phone)],local:true)
    func sync(_ device: inout Journal, export: Bool = false) throws -> ExchangeResult {
        let delta = try DriveExchange.run(directory:cloud,local:device.archive,now:at(20),publishToday:export)
        #expect(delta.warnings.isEmpty)
        try device.append(delta.received,local:false)
        return delta
    }
    #expect(try sync(&phone).sent == 1)
    #expect(try sync(&mac,export:true).received.count == 2)
    #expect(try sync(&phone).received.count == 2)
    #expect(try sync(&mac).sent == 0)
    #expect(phone.archive.entries == mac.archive.entries)
    #expect(book(phone.archive.entries).day(start)[.commute] == 2700)
    #expect(book(phone.archive.entries).current.activity == .study)
    let file = cloud.appendingPathComponent("inbox.txt")
    let text = "SX1|2026-12-28T19:01:01.036+08:00|联通测试\n\nSX1|2026-12-28T19:05:00+08:00|工作\n"
    try text.write(to:file,atomically:true,encoding:.utf8)
    #expect(try sync(&mac,export:true).latestCheck != nil)
    #expect(try sync(&phone).received.count == 1)
    #expect(try sync(&phone).received.count == 0)
    #expect(phone.archive.entries.count == 5)
    #expect(book(mac.archive.entries).current.activity == .work)
    #expect(try String(contentsOf:file,encoding:.utf8) == text)
    #expect(try String(contentsOf:cloud.appendingPathComponent("today.txt"),encoding:.utf8).contains("联通测试"))
    let last = try #require(book(phone.archive.entries).lastAction)
    try phone.append([Entry(.undo(last.id),at:at(19,8),source:.phone)],local:true)
    _ = try sync(&phone)
    _ = try sync(&mac)
    #expect(book(mac.archive.entries).current.activity == .study)
    #expect(mac.archive.entries == phone.archive.entries)
    let phoneData = try #require(FileManager.default.contentsOfDirectory(at:cloud,includingPropertiesForKeys:nil)
        .first(where: { $0.lastPathComponent.contains(phone.archive.writer.uuidString) }))
    let damaged = Data("incomplete".utf8)
    try damaged.write(to:phoneData)
    let failed = try DriveExchange.run(directory:cloud,local:phone.archive)
    #expect(!failed.warnings.isEmpty)
    #expect(try Data(contentsOf:phoneData) == damaged)
}

@Test func shortcutParsing() {
    let sample = "SX1|2026-12-28T18:05:00.000+08:00|离开公司\r\nSX1|2026-12-28T10:50:00Z|到家\nbad line\n\n"
    let inbox = Inbox(sample)
    #expect(inbox.rejected == 1)
    #expect(book(inbox.records).pending.first?.duration == 2700)
    #expect(Inbox("SX1|2026-12-28T10:50:00Z|联通测试\n").records.isEmpty)
    #expect(Inbox("SX1|2026-12-28T10:50:00Z|暂停\n").records.first?.action == .change(.untracked,note:""))
}

@Test func arrivalTransitionIsPartOfConfirmation() throws {
    let rows = [event(9,0,.work)] + ride
    let before = book(rows)
    let hint = try #require(before.pending.first)
    #expect(before.current.activity == .work)
    #expect(hint.afterArrival == .life)
    let pieces = try Journey.pieces(start:hint.start,end:hint.end)
    let confirm = Entry(.edit(pieces,suggestion:hint.id,after:hint.afterArrival),at:at(19))
    try confirm.validate()
    let result = book(rows + [confirm])
    #expect(result.pending.isEmpty)
    #expect(result.day(start)[.commute] == 45*60)
    #expect(result.day(start)[.life] == 20*60)
    #expect(result.current.activity == .life)
    #expect(result.current.start == at(18,50))
    let reverted = book(rows + [confirm,Entry(.undo(confirm.id),at:at(19,5))])
    #expect(reverted.current == before.current)
    #expect(reverted.pending == [hint])
    #expect(reverted.day(start).spans == before.day(start).spans)
    let later = book(rows + [confirm,event(18,55,.meal,device:.phone)])
    #expect(later.current.start == at(18,55))
    #expect(later.day(start)[.life] == 5*60)
    #expect(later.day(start)[.meal] == 15*60)
    let sameTime = book(rows + [confirm,event(18,50,.study,device:.phone)])
    #expect(sameTime.current.activity == .study)
    #expect(sameTime.day(start)[.life] == 0)
    #expect(book(sample + ride).pending.first?.afterArrival == nil)
}

@Test func forgotToEndCommute() throws {
    let rows = [event(9,0,.work),event(18,7,.commute,device:.phone)] + ride
    let hint = try #require(book(rows).pending.first)
    #expect(hint.original == .commute)
    #expect(hint.afterArrival == .life)
    #expect(hint.start == at(18,7))
    let parts = try Journey.pieces(start:hint.start,end:hint.end)
    let confirmed = Entry(.edit(parts,suggestion:hint.id,after:hint.afterArrival),at:at(19))
    let ledger = book(rows + [confirmed])
    #expect(ledger.day(start)[.commute] == 43*60)
    #expect(ledger.current.activity == .life)
    #expect(book(rows + [event(18,52,.meal)]).pending.isEmpty)
    let morning = [Entry(.boundary(.leaveHome),at:at(7,55)),Entry(.boundary(.enterOffice),at:at(8,40))]
    #expect(book(morning, at(9)).pending.first?.afterArrival == .work)
    #expect(book(morning, at(9)).day(start).recorded == 0)
}

@Test func delayedManualChangeDoesNotGetErasedByGPS() throws {
    let rows = [event(9,0,.work)] + ride
    let hint = try #require(book(rows).pending.first)
    let pieces = try Journey.pieces(start:hint.start,end:hint.end)
    let gps = Entry(.edit(pieces,suggestion:hint.id,after:.life),at:at(19))
    let phone = event(18,25,.meal,device:.phone)
    let merged = book(rows + [gps,phone])
    #expect(merged.current.activity == .meal)
    // The new switch now truncates only the remaining trip. The first
    // twenty minutes were explicitly confirmed, so preserve them.
    #expect(merged.handoffs.last?.time == at(18,25))
    #expect(merged.handoffs.last?.originalEnd == at(18,50))
    #expect(merged.day(start)[.commute] == 1200)
    #expect(merged.current.start == at(18,25))
    #expect(merged.reviewCount == 0)
    let read = book(rows + [phone,gps,Entry(.dismiss(hint.id),at:at(19,7))])
    #expect(read.reviewCount == 0)
    #expect(read.day(start).spans == merged.day(start).spans)
    let reverted = book(rows + [phone,gps,Entry(.undo(phone.id),at:at(19,8))])
    #expect(reverted.current.activity == .life)
    #expect(reverted.day(start)[.commute] == 2700)
}

@Test func quotaErrorsAreDistinctFromLocalSuccess() {
    let quota = NSError(domain:NSCocoaErrorDomain,code:NSUbiquitousFileNotUploadedDueToQuotaError)
    let provider = NSError(domain:"NSFileProviderErrorDomain",code:-1003)
    let masked = NSError(domain:NSCocoaErrorDomain,code:1,userInfo:[NSUnderlyingErrorKey:quota])
    #expect(DriveExchange.uploadWarning(provider) == DriveExchange.quotaWarning)
    #expect(DriveExchange.uploadWarning(masked) == DriveExchange.quotaWarning)
    #expect(DriveExchange.uploadWarning(LedgerError.missingFolder) != DriveExchange.quotaWarning)
}

@Test func transferBackupAndAirDropAreIdempotent() throws {
    let directory = try temporary()
    defer { try? FileManager.default.removeItem(at:directory) }
    let seeds = sample + ride
    let file = directory.appendingPathComponent("copy.json")
    let data = try Transfer(entries:seeds).data()
    try data.write(to:file)
    var target = Archive()
    #expect(try target.merge(Transfer.load(file).entries) == seeds.count)
    #expect(try target.merge(Transfer.load(file).entries) == 0)
    #expect(book(target.entries).pending == book(seeds).pending)
    let text = Data("SX1|2026-12-28T19:00:00+08:00|学习\n".utf8)
    let imported = try Transfer(data:text,allowText:true)
    #expect(try target.merge(imported.entries) == 1)
    #expect(try target.merge(Inbox(String(decoding:text,as:UTF8.self)).records) == 0)
    #expect(book(target.entries).current.activity == .study)
    #expect(throws: LedgerError.self) { try Transfer(data:text) }
    #expect(throws: LedgerError.self) { try Transfer(data:text + Data("bad".utf8),allowText:true) }
    #expect(throws: LedgerError.self) { try Transfer(data:Data("{\"xuyuFormat\":2,\"entries\":[]}".utf8)) }
    #expect(!String(decoding:data,as:UTF8.self).contains("places.json"))
}
