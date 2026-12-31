import Foundation

/// A derived adjustment. The immutable journal and the data exchanged with
/// other devices keep every tap, manual revision and GPS confirmation.
public struct ShortActivityMerge: Equatable, Identifiable, Sendable {
    public let start: Date
    public let end: Date
    public let activity: Activity
    public let into: Activity
    public var id: Date { start }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Resolve history once, before clipping days, charts, or export ranges.
/// Otherwise a perfectly valid eight-minute commute split by midnight could
/// incorrectly disappear from both days.
struct ActivityTimeline: Sendable {
    private let spans: [Span]
    let merges: [ShortActivityMerge]
    var last: Span? { spans.last }

    init(changes: [Entry], edits: [Span], until now: Date, current: Running) {
        let first = edits.reduce(changes.first?.timestamp ?? now) { min($0, $1.start) }
        var raw = [Span]()
        raw.reserveCapacity(changes.count + edits.count * 2 + 1)
        var segment = Span(.untracked, from: first, to: now)
        for event in changes where event.timestamp < now {
            guard case let .change(activity, note) = event.action else { continue }
            if segment.start < event.timestamp {
                segment.end = event.timestamp
                raw.append(segment)
            }
            segment = Span(activity, from: event.timestamp, to: now, note: note)
        }
        if segment.duration > 0 { raw.append(segment) }

        // Independent starts have already been reconciled. Overlays left
        // here intentionally revise the time selected in the editor.
        // Only replace the touched subrange instead of scanning every year.
        for edit in edits {
            guard let patch = edit.clipped(to: first, now) else { continue }
            let lo = Self.firstEnding(after: patch.start, in: raw)
            guard lo < raw.count else { continue }
            var hi = lo + 1
            while hi < raw.count && raw[hi].start < patch.end { hi += 1 }
            var replacement = [Span]()
            if let head = raw[lo].clipped(to: first, patch.start) { replacement.append(head) }
            replacement.append(patch)
            if let tail = raw[hi - 1].clipped(to: patch.end, now) { replacement.append(tail) }
            raw.replaceSubrange(lo..<hi, with: replacement)
        }

        var output = [Span]()
        output.reserveCapacity(raw.count)
        var folded = [ShortActivityMerge]()
        var i = 0
        while i < raw.count {
            // A tag change alone does not end an activity. Count the whole
            // continuous run, keeping its individual notes if it survives.
            let activity = raw[i].activity
            var j = i + 1
            while j < raw.count && raw[j].activity == activity { j += 1 }
            let start = raw[i].start, end = raw[j - 1].end
            let open = end == now && current.activity == activity && current.start != nil
            let elapsed = end.timeIntervalSince(start)
            if !open, activity != .untracked, Ledger.isShortActivity(elapsed),
               let previous = output.last, previous.activity != .untracked, previous.end == start {
                // A chain of short runs inherits the last retained activity,
                // including its note. Explicit pauses never become active time.
                if activity != previous.activity {
                    folded.append(ShortActivityMerge(start: start, end: end, activity: activity, into: previous.activity))
                }
                output[output.count - 1].end = end
            } else {
                for part in raw[i..<j] {
                    if let last = output.last, last.activity == part.activity,
                       last.note == part.note, last.end == part.start {
                        output[output.count - 1].end = part.end
                    } else {
                        output.append(part)
                    }
                }
            }
            i = j
        }
        // intervals(from:until:) supplies the empty prefix on demand. Keeping
        // an explicit leading pause too would split a single blank into two.
        if let first = output.first, first.activity == .untracked && first.note.isEmpty {
            output.removeFirst()
        }
        spans = output
        merges = folded
    }

    func intervals(from start: Date, until end: Date) -> [Span] {
        guard start < end else { return [] }
        let first = Self.firstEnding(after: start, in: spans)
        guard first < spans.count && spans[first].start < end else {
            return [Span(.untracked, from: start, to: end)]
        }
        var result = [Span]()
        if start < spans[first].start {
            result.append(Span(.untracked, from: start, to: spans[first].start))
        }
        for span in spans[first...] {
            guard span.start < end else { break }
            if let part = span.clipped(to: start, end) { result.append(part) }
        }
        return result
    }

    private static func firstEnding(after date: Date, in spans: [Span]) -> Int {
        var lo = 0, hi = spans.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if spans[mid].end <= date { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
