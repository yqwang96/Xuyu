import Foundation
#if SWIFT_PACKAGE
import TimeCore
#endif

/// A read-only, deterministic dataset for "查看示例". It has no Journal, no
/// sync transport and no location events. Never merge it into a TimeStore.
enum AnalyticsExample {
    static let ledger: Ledger = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let start = cal.date(from: DateComponents(year: 2025, month: 1, day: 1))!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 21, minute: 42))!
        let thisWeek = ReportPeriod.week.range(at: now, in: cal).start
        var entries: [Entry] = []
        var day = start, index = 0
        while day < now {
            let weekday = (cal.component(.weekday, from: day) + 5) % 7
            let month = cal.component(.month, from: day)
            let latest = day >= thisWeek
            let next = cal.date(byAdding: .day, value: 1, to: day)!
            func event(_ minutes: Int, _ kind: Activity, _ note: String = "") {
                let date = next.timeIntervalSince(day) == 86400 ? day.addingTimeInterval(60 * Double(minutes)) :
                    (cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day)
                entries.append(Entry(.change(kind, note: note), at: date, source: .phone, id: "example-\(entries.count)"))
            }
            let leave = [478, 485, 472, 492, 480][min(weekday, 4)]
            let holiday = (month == 2 && (10...16).contains(cal.component(.day, from: day))) ||
                (month == 8 && (3...13).contains(cal.component(.day, from: day)))
            event(0, .sleep)
            if weekday < 5 && !holiday {
                let outbound = [38, 44, 33, 42, 36][weekday] + (latest ? 0 : index % 9)
                let homebound = [41, 46, 35, 50, 39][weekday] + (latest ? 0 : index % 5)
                let finish = [1085, 1172, 1018, 1127, 973][weekday] + (latest ? 0 : (index * 17) % 83 - 26)
                event(409 + index % 19, .life)
                event(450, .meal)
                event(leave, .commute, "上班")
                event(leave + outbound, .work, "研发")
                event(720, .meal)
                event(766, .exercise)
                event(797, .work, "产品")
                event(906, .work, "会议")
                event(finish, .commute, "下班")
                event(finish + homebound, .life)
                let dinner = max(1140, finish + homebound + 10)
                event(dinner, .meal)
                event(dinner + 35, .life)
                event(max(1260, dinner + 45), .study, "阅读")
                event(1340, .leisure)
                event(1380 + index % 27, .sleep)
            } else {
                event(474 + index % 22, .life)
                event(514, .meal)
                event(557, .exercise, "跑步")
                event(628, weekday == 5 && !holiday ? .work : .study, weekday == 5 && !holiday ? "研发" : "阅读")
                event(754, .meal)
                event(815, .life)
                event(969, .leisure)
                event(1090, .meal)
                event(1152, .life)
                event(1260, .study)
                event(1388, .sleep)
            }
            day = next
            index += 1
        }
        return Ledger(entries, now: now, calendar: cal)
    }()
}
