import Foundation

/// A read-only explanation of a transition between devices, before the
/// five-minute rule. This is derived from the journal, never sent as a tap.
public struct DeviceHandoff: Identifiable, Equatable, Sendable {
    public var id: Date { time }
    public let time: Date
    public let from: Device
    public let previous: Activity
    public let originalEnd: Date?
    public let to: Device
    public let next: Activity
}

/// Reconcile independent starts before overlaying deliberate corrections.
/// A save timestamp sorts corrections of the same observed data. It cannot
/// extend an offline interval past a later start on the other device.
struct DeviceTimeline {
    private struct Window: Hashable {
        let id: String
        let part: Int
    }
    private struct Start {
        let owner: Entry
        let time: Date
        let activity: Activity
        let end: Date?
        let isArrival: Bool
        let isTrip: Bool
        let part: Int
        var key: Window { Window(id: owner.id, part: part) }
        var isFill: Bool { owner.context?.selected.map { $0 != part } ?? false }

        init(_ owner: Entry, _ time: Date, _ activity: Activity,
             end: Date? = nil, arrival: Bool = false, trip: Bool = false, part: Int = 0) {
            self.owner = owner
            self.time = time
            self.activity = activity
            self.end = end
            self.isArrival = arrival
            self.isTrip = trip
            self.part = part
        }

        static func before(_ lhs: Self, _ rhs: Self) -> Bool {
            if lhs.time != rhs.time { return lhs.time < rhs.time }
            // At the exact arrival instant a real switch takes priority.
            if lhs.isArrival != rhs.isArrival { return lhs.isArrival }
            if (lhs.owner.source == .shortcut) != (rhs.owner.source == .shortcut) {
                return lhs.owner.source == .shortcut
            }
            return Entry.order(lhs.owner, rhs.owner)
        }

        func independent(of other: Self) -> Bool {
            owner.source != other.owner.source &&
            owner.context?.seen.contains(other.owner.id) != true &&
            other.owner.context?.seen.contains(owner.id) != true
        }

        func handoff(to new: Self) -> DeviceHandoff {
            let prior: Activity
            if case .edit(let parts, _, _) = owner.action, !isArrival {
                prior = parts.last(where: { $0.start < new.time && new.time <= $0.end })?.activity ?? activity
            } else { prior = activity }
            return DeviceHandoff(time: new.time, from: owner.source, previous: prior,
                                 originalEnd: end, to: new.owner.source, next: new.activity)
        }
    }

    private(set) var starts = [Entry]()
    private(set) var patches = [Span]()
    private(set) var handoffs = [DeviceHandoff]()

    init(_ entries: [Entry]) {
        var ordered = [Start]()
        ordered.reserveCapacity(entries.count)
        for entry in entries {
            switch entry.action {
            case .change(let activity, _):
                ordered.append(Start(entry, entry.timestamp, activity))
            case .edit(let parts, let hint, let after):
                guard let first = parts.first, let end = parts.last?.end else { continue }
                // A reviewed trip and its stops are one decision. If an
                // unseen switch interrupts it, its arrival must not fire.
                if hint != nil {
                    ordered.append(Start(entry, first.start, first.activity, end: end, trip: true))
                } else {
                    for (i, span) in parts.enumerated() {
                        ordered.append(Start(entry, span.start, span.activity, end: span.end, part: i))
                    }
                }
                if let after { ordered.append(Start(entry, end, after, arrival: true)) }
            default: break
            }
        }
        ordered.sort(by: Start.before)
        var active = [Start]()
        var cuts = [Window: Date]()
        var live: Start?
        var transitions = [Date: DeviceHandoff]()
        for item in ordered {
            let instant = item.time
            if item.isArrival && cuts[item.key] != nil { continue }
            if item.isFill {
                // Changing the bounds of an existing record can create
                // filler on either side. It is not a genuine new activity.
                // Never interrupt a real remote start with that filler.
                let otherWindow = active.contains { ($0.end ?? instant) > instant && $0.independent(of: item) }
                let priorCut = item.owner.context?.selected.flatMap { cuts[Window(id: item.owner.id, part: $0)] }
                if otherWindow || live?.independent(of: item) == true || priorCut != nil {
                    cuts[item.key] = instant
                    continue
                }
                active.append(item)
                continue
            }
            var clipped: Start?
            // Keep only concurrent windows. Earlier windows never come
            // back after a shorter, later-starting one ends.
            active.removeAll { prior in
                guard let end = prior.end, end > instant else { return true }
                let interruptedTrip = prior.isTrip && !item.isArrival && item.end == nil && prior.time < instant
                guard interruptedTrip || prior.independent(of: item) else { return false }
                cuts[prior.key] = instant
                clipped = prior
                return true
            }
            if let prior = clipped ?? live, !prior.isFill, prior.independent(of: item), prior.activity != .untracked,
               prior.activity != item.activity || prior.end != nil {
                transitions[instant] = prior.handoff(to: item)
            }
            if item.end != nil {
                if let prior = live, prior.independent(of: item), prior.activity != .untracked {
                    // End a running, unseen foreign timer. A finite edit
                    // does not itself start another timer when it ends.
                    // This barrier exists only in this projection.
                    starts.append(Entry(.change(.untracked, note: ""), at: instant,
                                        source: item.owner.source, id: "cut:" + item.owner.id))
                    live = nil
                }
                active.append(item)
            } else {
                live = item
                if item.isArrival {
                    starts.append(Entry(.change(item.activity, note: ""), at: instant,
                                        source: item.owner.source, id: "arrival:" + item.owner.id))
                } else {
                    starts.append(item.owner)
                }
            }
        }
        // Replay ordinary revisions in save order on the surviving range
        // only. A later deliberate edit can still correct a merged day.
        for entry in entries {
            guard case .edit(let parts, let hint, _) = entry.action else { continue }
            for (index, part) in parts.enumerated() {
                let key = Window(id: entry.id, part: hint == nil ? index : 0)
                let limit = cuts[key] ?? part.end
                if let piece = part.clipped(to: part.start, limit) { patches.append(piece) }
            }
        }
        handoffs = transitions.values.sorted { $0.time < $1.time }
    }
}
