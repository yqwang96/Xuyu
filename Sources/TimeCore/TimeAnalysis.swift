import Foundation

/// Calendar periods are half-open. Weeks always begin on the local Monday,
/// independent of the device's "first weekday" preference.
public enum ReportPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, year
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .day: "日"
        case .week: "周"
        case .month: "月"
        case .year: "年"
        }
    }

    public func range(at date: Date, in calendar: Calendar) -> DateInterval {
        if self == .week {
            let offset = (calendar.component(.weekday, from: date) + 5) % 7
            let monday = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -offset, to: date)!)
            return DateInterval(start: monday, end: calendar.startOfDay(for: calendar.date(byAdding: .day, value: 7, to: monday)!))
        }
        let component: Calendar.Component = self == .year ? .year : (self == .month ? .month : .day)
        return calendar.dateInterval(of: component, for: date)!
    }

    public func move(_ date: Date, by count: Int, in calendar: Calendar) -> Date {
        let component: Calendar.Component
        switch self {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        return calendar.date(byAdding: component, value: count, to: date) ?? date
    }

    /// Compare complete periods in full. For an ongoing period compare the
    /// same local clock position. If that position never existed (e.g. 31 March
    /// vs February, or the skipped hour on a spring DST day), omit the delta.
    func previous(_ range: DateInterval, until: Date, in calendar: Calendar) -> DateInterval? {
        guard until > range.start else { return nil }
        let prior = self.range(at: range.start.addingTimeInterval(-1), in: calendar)
        guard until < range.end else { return prior }
        let cutoff = move(until, by: -1, in: calendar)
        guard cutoff > prior.start, cutoff < prior.end else { return nil }
        var fields: Set<Calendar.Component> = [.hour, .minute, .second]
        switch self {
        case .day: break
        case .week: fields.insert(.weekday)
        case .month: fields.insert(.day)
        case .year: fields.formUnion([.month, .day])
        }
        guard fields.allSatisfy({ calendar.component($0, from: cutoff) == calendar.component($0, from: until) }) else { return nil }
        return DateInterval(start: prior.start, end: cutoff)
    }
}

public enum ReportMetric: Hashable, Sendable {
    case workAndCommute, recorded, category(Activity)

    public var title: String {
        switch self {
        case .workAndCommute: "工作与通勤"
        case .recorded: "全部活动"
        case .category(let item): item.title
        }
    }
}

public struct TimeTotals: Sendable {
    public private(set) var values: [Activity: TimeInterval] = [:]
    public var recorded: TimeInterval { Activity.buttons.reduce(0) { $0 + self[$1] } }
    public var elapsed: TimeInterval { recorded + self[.untracked] }
    public var coverage: Double? { elapsed > 0 ? recorded / elapsed : nil }
    public var ranked: [Activity] {
        Activity.buttons.filter { self[$0] > 0 }.sorted { self[$0] > self[$1] }
    }
    public subscript(_ activity: Activity) -> TimeInterval { values[activity, default: 0] }
    public func duration(_ metric: ReportMetric) -> TimeInterval {
        switch metric {
        case .workAndCommute: self[.work] + self[.commute]
        case .recorded: recorded
        case .category(let item): self[item]
        }
    }
    public func fraction(_ activity: Activity) -> Double? {
        guard activity != .untracked, recorded > 0 else { return nil }
        return self[activity] / recorded
    }
    fileprivate mutating func add(_ values: [Activity: TimeInterval]) {
        for (key, duration) in values { self.values[key, default: 0] += duration }
    }
}

public struct TimeBucket: Sendable, Identifiable {
    public let range: DateInterval
    public var id: Date { range.start }
    public let totals: TimeTotals
    public var future: Bool { totals.elapsed == 0 }
}

public struct ActivityPattern: Sendable {
    public let activeDays: Int
    public let segments: Int
    public let duration: TimeInterval
    public let longest: DateInterval?
    public var perActiveDay: TimeInterval? { activeDays > 0 ? duration / Double(activeDays) : nil }
    public var perSegment: TimeInterval? { segments > 0 ? duration / Double(segments) : nil }
}

public struct TagSummary: Sendable, Identifiable {
    public struct Key: Hashable, Sendable {
        public let activity: Activity
        public let note: String
    }
    public let id: Key
    public let duration: TimeInterval
}

public struct TimeAnalysis: Sendable {
    public let period: ReportPeriod
    public let calendar: Calendar
    public let range: DateInterval
    public let until: Date
    public let days: [DayReport]
    public let totals: TimeTotals
    public let buckets: [TimeBucket]
    public let previousRange: DateInterval?
    public let previous: TimeTotals?
    public let tags: [TagSummary]
    public var ongoing: Bool { until < range.end }
    public var recordedDays: Int { days.filter(\.hasData).count }

    public func difference(_ metric: ReportMetric) -> TimeInterval? {
        guard let previous, previous.recorded > 0, totals.recorded > 0 else { return nil }
        return totals.duration(metric) - previous.duration(metric)
    }

    /// Adjacent intervals of one activity are a single stretch even when its
    /// note changes, or the timeline splits it at midnight. A stop breaks it.
    public func pattern(for activity: Activity) -> ActivityPattern {
        var count = 0, activeDays = 0
        var current: DateInterval?, longest: DateInterval?
        for day in days where day[activity] > 0 {
            activeDays += 1
            for span in day.spans where span.activity == activity {
                if current?.end != span.start { count += 1 }
                let start = current.flatMap { $0.end == span.start ? $0.start : nil } ?? span.start
                let segment = DateInterval(start: start, end: span.end)
                if segment.duration > (longest?.duration ?? 0) { longest = segment }
                current = segment
            }
        }
        return ActivityPattern(activeDays: activeDays, segments: count, duration: totals[activity], longest: longest)
    }

    public func peak(for metric: ReportMetric) -> (day: Date, duration: TimeInterval)? {
        var peak: (day: Date, duration: TimeInterval)?
        for day in days where day.hasData {
            let duration: TimeInterval
            switch metric {
            case .workAndCommute: duration = day.workRelated
            case .recorded: duration = day.recorded
            case .category(let activity): duration = day[activity]
            }
            if duration > (peak?.duration ?? 0) { peak = (day.id, duration) }
        }
        return peak
    }

    public init(_ ledger: Ledger, period: ReportPeriod, at date: Date) {
        let cal = ledger.calendar
        let range = period.range(at: min(date, ledger.now), in: cal)
        let until = min(range.end, ledger.now)
        self.period = period
        calendar = cal
        self.range = range
        self.until = until

        var days: [DayReport] = []
        var totals = TimeTotals()
        var labels: [TagSummary.Key: TimeInterval] = [:]
        var cursor = range.start
        while cursor < range.end {
            let day = ledger.day(cursor)
            days.append(day)
            totals.add(day.totals)
            for span in day.spans where !span.note.isEmpty && span.activity != .untracked {
                labels[.init(activity: span.activity, note: span.note), default: 0] += span.duration
            }
            cursor = day.range.end
        }
        self.days = days
        self.totals = totals
        tags = labels.map { TagSummary(id: $0.key, duration: $0.value) }.sorted {
            if $0.duration != $1.duration { return $0.duration > $1.duration }
            if $0.id.activity != $1.id.activity { return $0.id.activity.rawValue < $1.id.activity.rawValue }
            return $0.id.note < $1.id.note
        }

        var buckets: [TimeBucket] = []
        switch period {
        case .day:
            // Walk actual hour boundaries, including both occurrences of a
            // repeated local hour. Do not manufacture 24 equal slices on DST days.
            cursor = range.start
            while cursor < range.end {
                let next = min(cal.dateInterval(of: .hour, for: cursor)!.end, range.end)
                var value = TimeTotals()
                for part in days[0].spans {
                    if let hit = part.clipped(to: cursor, next) { value.add([hit.activity: hit.duration]) }
                }
                buckets.append(TimeBucket(range: DateInterval(start: cursor, end: next), totals: value))
                cursor = next
            }
        case .week, .month:
            for day in days {
                var value = TimeTotals()
                value.add(day.totals)
                buckets.append(TimeBucket(range: day.range, totals: value))
            }
        case .year:
            var index = 0
            while index < days.count {
                let month = cal.dateInterval(of: .month, for: days[index].id)!
                var value = TimeTotals()
                while index < days.count && days[index].id < month.end {
                    value.add(days[index].totals)
                    index += 1
                }
                buckets.append(TimeBucket(range: month, totals: value))
            }
        }
        self.buckets = buckets

        let prior = period.previous(range, until: until, in: cal)
        previousRange = prior
        // Use the same corrected day reports as the timeline. Limit the last
        // day to the comparison cutoff so later activities cannot leak in.
        if let prior, totals.recorded > 0 {
            var value = TimeTotals()
            cursor = prior.start
            while cursor < prior.end {
                let day = ledger.day(cursor)
                if day.range.end <= prior.end { value.add(day.totals) }
                else {
                    for part in day.spans {
                        if let hit = part.clipped(to: cursor, prior.end) { value.add([hit.activity: hit.duration]) }
                    }
                }
                cursor = day.range.end
            }
            previous = value
        } else { previous = nil }
    }
}
