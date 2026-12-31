import Foundation

/// Time controls edit a value copy. The ledger is touched only on Save.
/// Calendar changes preserve wall-clock times, duration buttons preserve
/// the end instant and subtract the requested number of elapsed minutes.
public struct EditWindow: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var stopStart: Date
    public var stopEnd: Date
    public var hasStop = false

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
        let third = max(0, end.timeIntervalSince(start)) / 3
        stopStart = start.addingTimeInterval(third).startOfMinute
        stopEnd = start.addingTimeInterval(2 * third).startOfMinute
        suggestStop()
    }

    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var paused: TimeInterval { hasStop ? stopEnd.timeIntervalSince(stopStart) : 0 }
    public var hasValidStop: Bool {
        !hasStop || (stopStart >= start && stopStart < stopEnd && stopEnd <= end && paused < duration)
    }
    public var stopInterval: DateInterval? {
        guard hasStop, hasValidStop else { return nil }
        return DateInterval(start: stopStart, end: stopEnd)
    }

    public func problem(now: Date, replacing original: Span?) -> String? {
        if duration <= 0 { return "结束时间需晚于开始时间。" }
        if end > now { return "结束时间不能晚于现在。" }
        if !hasValidStop { return LedgerError.invalidStop.localizedDescription }
        if let original, start >= original.end || end <= original.start {
            return "调整后的时段需与原时段重叠。要记录其他时段，请使用「补记」。"
        }
        if duration > 8 * 86400 && !hasStop { return "单个时段不能超过 8 天，请分段补记。" }
        return nil
    }

    public mutating func setMinutes(_ minutes: Int) {
        guard minutes > 0 else { return }
        start = end.addingTimeInterval(-Double(minutes) * 60)
        if !hasStop { suggestStop() }
    }

    public mutating func suggestStop() {
        guard duration > 0 else { return }
        let a = start.addingTimeInterval(duration / 3)
        let b = start.addingTimeInterval(2 * duration / 3)
        stopStart = a.startOfMinute < start ? a : a.startOfMinute
        stopEnd = b.startOfMinute <= stopStart ? b : b.startOfMinute
    }

    public struct Impact: Equatable, Sendable {
        public let merges: [ShortActivityMerge]
        public let credited: TimeInterval
    }

    /// A short manual interval can extend an adjacent run of the same type,
    /// or be the first record after a pause. Use the identical projection as
    /// Save instead of guessing the outcome from the duration alone.
    public func shortActivityImpact(in ledger: Ledger, activity: Activity, original: Span? = nil,
                                    journey: Journey? = nil, after: Activity? = nil,
                                    observing history: [Entry]? = nil) -> Impact? {
        guard activity != .untracked, duration > 0, hasValidStop else { return nil }
        let parts: [Span]
        if journey != nil {
            guard let trip = try? Journey.pieces(start: start, end: end, stop: stopInterval) else { return nil }
            parts = trip
        } else {
            guard Ledger.isShortActivity(duration) else { return nil }
            let draft = Span(activity, from: start, to: end)
            if let original {
                guard let revision = try? ledger.revision(of: original, to: draft) else { return nil }
                parts = revision
            } else { parts = [draft] }
        }
        guard parts.contains(where: { Ledger.isShortActivity($0.duration) }) else { return nil }
        let at = max(ledger.now, end).addingTimeInterval(0.001)
        let selected = journey == nil ? parts.firstIndex { $0.start == start && $0.end == end } : nil
        let event = Entry(.edit(parts, suggestion: journey?.id, after: after), at: at,
                          observing: history ?? ledger.entries, selectedPart: selected)
        let preview = Ledger(ledger.entries + [event], now: at, calendar: ledger.calendar)
        let changes = preview.shortActivityMerges.filter { $0.start < end && start < $0.end }
        guard !changes.isEmpty else { return nil }
        let counted = preview.intervals(from: start, to: end)
            .filter { $0.activity == activity }.reduce(0) { $0 + $1.duration }
        return Impact(merges: changes, credited: counted)
    }

    /// Shifting a range is atomic. Do not silently relocate a missing local
    /// hour during a daylight saving transition.
    public func moved(to date: Date, in calendar: Calendar,
                      only endpoint: WritableKeyPath<EditWindow, Date>? = nil) -> EditWindow? {
        let first = calendar.startOfDay(for: self[keyPath: endpoint ?? \.start])
        let day = calendar.startOfDay(for: date)
        guard let offset = calendar.dateComponents([.day], from: first, to: day).day else { return nil }
        if offset == 0 { return self }
        func shift(_ value: Date) -> Date? {
            guard let next = calendar.date(byAdding: .day, value: offset, to: value),
                  calendar.component(.hour, from: next) == calendar.component(.hour, from: value),
                  calendar.component(.minute, from: next) == calendar.component(.minute, from: value) else { return nil }
            return next
        }
        if let endpoint {
            guard let newTime = shift(self[keyPath: endpoint]) else { return nil }
            var copy = self
            copy[keyPath: endpoint] = newTime
            return copy
        }
        guard let a = shift(start), let b = shift(end) else { return nil }
        var next = EditWindow(start: a, end: b)
        if hasStop {
            guard let p = shift(stopStart), let q = shift(stopEnd) else { return nil }
            next.hasStop = true
            next.stopStart = p
            next.stopEnd = q
        }
        return next
    }
}

/// The two dials describe a local clock, not elapsed time. Rolling either
/// dial through zero never carries into the other dial or changes the day.
public struct ClockSelection: Equatable, Sendable {
    public private(set) var anchor: Date
    public var hour: Int
    public var minute: Int

    public init(_ date: Date, in calendar: Calendar) {
        anchor = date
        hour = calendar.component(.hour, from: date)
        minute = calendar.component(.minute, from: date)
    }

    public func instant(in calendar: Calendar) -> Date? {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        // Opening a recorded time and pressing Done must not round off seconds.
        if calendar.component(.hour, from: anchor) == hour,
           calendar.component(.minute, from: anchor) == minute { return anchor }
        func match(_ policy: Calendar.RepeatedTimePolicy) -> Date? {
            guard let result = calendar.date(bySettingHour: hour, minute: minute, second: 0,
                                             of: anchor, matchingPolicy: .strict, repeatedTimePolicy: policy),
                  calendar.isDate(result, inSameDayAs: anchor),
                  calendar.component(.hour, from: result) == hour,
                  calendar.component(.minute, from: result) == minute else { return nil }
            return result
        }
        guard let first = match(.first) else { return nil }
        // On a fall-back day keep the original UTC offset when possible.
        let zone = calendar.timeZone
        if zone.secondsFromGMT(for: first) != zone.secondsFromGMT(for: anchor),
           let last = match(.last), zone.secondsFromGMT(for: last) == zone.secondsFromGMT(for: anchor) {
            return last
        }
        return first
    }

    /// Unlike the dials, an explicit ±5/15 minute step is elapsed time.
    public mutating func shift(_ minutes: Int, in calendar: Calendar) {
        guard let date = instant(in: calendar) else { return }
        self = Self(date.startOfMinute.addingTimeInterval(Double(minutes) * 60), in: calendar)
    }

    public mutating func useTime(of date: Date, in calendar: Calendar) {
        hour = calendar.component(.hour, from: date)
        minute = calendar.component(.minute, from: date)
    }
}
