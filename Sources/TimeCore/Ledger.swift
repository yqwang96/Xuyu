import Foundation

public struct Running: Equatable, Sendable {
    public var activity: Activity
    public var start: Date?
    public var source: Device?
    public var note: String
    public func elapsed(at date: Date) -> TimeInterval { max(0, date.timeIntervalSince(start ?? date)) }
}

public struct DayReport: Sendable, Identifiable {
    public let range: DateInterval
    public let until: Date
    public let spans: [Span]
    public let totals: [Activity: TimeInterval]
    public var id: Date { range.start }
    public var recorded: TimeInterval { totals.reduce(0) { $0 + ($1.key == .untracked ? 0 : $1.value) } }
    public var workRelated: TimeInterval { self[.work] + self[.commute] }
    public subscript(_ activity: Activity) -> TimeInterval { totals[activity] ?? 0 }
    public var hasData: Bool { recorded > 0 }

    public func endLabel(_ span: Span, calendar: Calendar = .current) -> String {
        span.end == range.end ? "24:00" : TimeText.clock(span.end, calendar: calendar)
    }
}

public struct Journey: Sendable, Identifiable, Equatable {
    public let id: String
    public let from: Place
    public let start: Date
    public let end: Date
    public let original: Activity
    public let afterArrival: Activity?
    public var confirmTitle: String {
        guard let next = afterArrival else { return "确认补记通勤" }
        if original == .commute { return "结束通勤，转" + next.title }
        return "补记并转" + next.title
    }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var title: String { from == .home ? "家 → 公司" : "公司 → 家" }

    public static func pieces(start: Date, end: Date, stop: DateInterval? = nil, note: String = "") throws -> [Span] {
        guard start < end else { throw LedgerError.invalidPeriod }
        guard let stop else { return [Span(.commute, from: start, to: end, note: note)] }
        guard stop.start >= start, stop.end <= end, stop.start < stop.end,
              stop.duration < end.timeIntervalSince(start) else { throw LedgerError.invalidStop }
        return [
            Span(.commute, from: start, to: stop.start, note: note),
            Span(.life, from: stop.start, to: stop.end, note: "中途办事"),
            Span(.commute, from: stop.end, to: end, note: note)
        ].filter { $0.duration > 0 }
    }
}

/// All calculations use half-open intervals. Day boundaries are local calendar
/// boundaries, including when a time zone changes its UTC offset.
public struct Ledger: Sendable {
    public let now: Date
    public let calendar: Calendar
    public let entries: [Entry]
    public let current: Running
    private let timeline: ActivityTimeline
    public var shortActivityMerges: [ShortActivityMerge] { timeline.merges }
    public static let minimumActivityMinutes = 5
    public static func isShortActivity(_ seconds: TimeInterval) -> Bool {
        // All journal timestamps have millisecond precision.
        seconds > 0 && (seconds * 1000).rounded() < Double(minimumActivityMinutes * 60_000)
    }
    public let pending: [Journey]
    public let handoffs: [DeviceHandoff]
    public var reviewCount: Int { pending.count }

    public init(_ entries: [Entry], now: Date = Date(), calendar: Calendar = .current) {
        self.now = now.toMilliseconds
        self.calendar = calendar
        let cutoff = now.toMilliseconds
        var seen = Set<String>()
        let sorted = entries.filter { $0.timestamp <= cutoff }.sorted(by: Entry.order).filter { seen.insert($0.id).inserted }
        let removed = Set(sorted.compactMap { event -> String? in
            if case .undo(let id) = event.action { return id }
            return nil
        })
        self.entries = sorted.filter { !removed.contains($0.id) }
        let resolved = DeviceTimeline(self.entries)
        handoffs = resolved.handoffs
        var changes: [Entry] = [], decisions = Set<String>()
        var boundaries: [(Entry, Boundary)] = []
        var running = Running(activity: .untracked, start: nil, source: nil, note: "")
        for event in self.entries {
            switch event.action {
            case .edit(_, let hint, _): if let hint { decisions.insert(hint) }
            case .boundary(let b): boundaries.append((event,b))
            case .dismiss(let id): decisions.insert(id)
            case .change, .undo: break
            }
        }
        for event in resolved.starts {
            guard case let .change(activity,note) = event.action else { continue }
            if running.activity != activity || running.note != note {
                changes.append(event)
                running = Running(activity:activity,start:event.timestamp,source:event.source,note:note)
            } else if running.start != nil {
                running.source = event.source
            }
        }
        timeline = ActivityTimeline(changes: changes, edits: resolved.patches, until: cutoff, current: running)
        if running.start != nil, let last = timeline.last {
            // Returning to the same activity after a discarded tap should
            // resume its original timer, even exactly at the boundary.
            let same = last.activity == running.activity && last.note == running.note
            running.start = same ? last.start : cutoff
        }
        current = running
        pending = Self.candidates(boundaries, changes: resolved.starts, patches: resolved.patches, decisions: decisions, now: cutoff)
    }

    public var lastAction: Entry? { entries.last(where: { $0.reversible }) }

    // Manual taps are time-ordered. Locate the first change strictly after the
    // boundary without rescanning years of history for every approved trip.
    private static func firstChange(after date:Date,in changes:[Entry]) -> Int? {
        var lo = 0, hi = changes.count
        while lo < hi {
            let mid = lo + (hi-lo)/2
            if changes[mid].timestamp <= date { lo = mid+1 } else { hi = mid }
        }
        return lo < changes.count ? lo : nil
    }

    private static func candidates(_ boundaries: [(Entry,Boundary)], changes: [Entry], patches: [Span],
                                   decisions: Set<String>, now: Date) -> [Journey] {
        var leaving: (Entry,Boundary)?
        var result: [Journey] = []
        for (event,b) in boundaries {
            if b.leaving {
                if let previous = leaving, previous.1 == b,
                   event.timestamp.timeIntervalSince(previous.0.timestamp) < 120 { continue }
                leaving = (event,b)
                continue
            }
            guard let (depart,origin) = leaving else { continue }
            leaving = nil     // returning to the same area also cancels the pending departure
            let a = depart.timestamp, z = event.timestamp
            let length = z.timeIntervalSince(a)
            let id = depart.id + "|" + event.id
            guard origin.location != b.location, (120...14400).contains(length),
                  now.timeIntervalSince(z) <= 7 * 86400, !decisions.contains(id) else { continue }
            // If the user has already classified any part by a manual edit, suppress the hint.
            guard !patches.contains(where: { $0.end > a && $0.start < z }) else { continue }
            var existing = Activity.untracked
            let index = firstChange(after:a,in:changes) ?? changes.count
            if index > 0, case let .change(k,_) = changes[index-1].action {
                existing = k
            }
            // A manual tap on arrival may precede the geofence callback by a minute.
            // Never include the user's new activity in a suggestion.
            var proposedEnd = z, proposedStart = a
            let inside = changes[index...].prefix(while: { $0.timestamp < z })
            if let during = inside.first {
                guard inside.count == 1 else { continue }
                if case .change(.commute,_) = during.action {
                    existing = .commute
                    proposedStart = during.timestamp
                } else {
                    guard z.timeIntervalSince(during.timestamp) <= 180 else { continue }
                    proposedEnd = during.timestamp
                }
            }
            guard proposedEnd.timeIntervalSince(proposedStart) >= 120 else { continue }
            let untouched = proposedEnd == z && (changes.last?.timestamp ?? .distantPast) < z &&
                !patches.contains(where: { $0.end > z })
            let next: Activity? = untouched ? (origin.location == .home ? .work : .life) : nil
            if existing == .commute && !untouched { continue }
            result.append(Journey(id: id, from: origin.location, start: proposedStart, end: proposedEnd, original: existing, afterArrival:next))
        }
        return result.reversed()
    }

    public func day(_ date: Date) -> DayReport {
        let range = calendar.dateInterval(of: .day, for: date)!
        let until = min(max(range.start, now), range.end)
        let parts = intervals(from: range.start, to: until)
        var totals: [Activity: TimeInterval] = [:]
        for span in parts { totals[span.activity, default: 0] += span.duration }
        return DayReport(range: range, until: until, spans: parts, totals: totals)
    }

    public func week(containing date: Date) -> [DayReport] {
        let start = calendar.startOfDay(for: date)
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        return (0..<7).map { day(calendar.date(byAdding: .day, value: $0 - offset, to: start)!) }
    }

    public func intervals(from: Date, to: Date) -> [Span] {
        timeline.intervals(from: from, until: min(to, now))
    }

    /// Reassign a selected span. When a boundary moves inward, the neighbouring
    /// activity fills the gap. Without a neighbour the gap remains untracked.
    public func revision(of original: Span?, to new: Span) throws -> [Span] {
        guard new.start < new.end, new.end <= now else { throw LedgerError.invalidPeriod }
        guard let original else { return [new] }
        guard new.overlaps(original) else { throw LedgerError.invalidPeriod }
        var parts: [Span] = []
        if original.start < new.start {
            let previous = intervals(from: original.start.addingTimeInterval(-1), to: original.start).last
            let neighbor = previous?.activity == original.activity ? nil : previous
            parts.append(Span(neighbor?.activity ?? .untracked, from: original.start, to: new.start, note: neighbor?.note ?? ""))
        }
        parts.append(new)
        if new.end < original.end {
            let following = intervals(from: original.end, to: original.end.addingTimeInterval(1)).first
            let neighbor = following?.activity == original.activity ? nil : following
            parts.append(Span(neighbor?.activity ?? .untracked, from: new.end, to: original.end, note: neighbor?.note ?? ""))
        }
        return parts
    }

    public func csv(days: [DayReport]) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = calendar.timeZone
        func field(_ value: String) -> String {
            let unsafe = ["=", "+", "-", "@", "\t", "\r", "\n"].contains(String(value.prefix(1)))
            return "\"" + (unsafe ? "'" : "") + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var lines = ["开始,结束,秒数,活动,备注"]
        for day in days {
            for p in day.spans {
                lines.append([formatter.string(from: p.start), formatter.string(from: p.end), String(Int(p.duration.rounded())),
                              field(p.activity.title), field(p.note)].joined(separator: ","))
            }
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}
