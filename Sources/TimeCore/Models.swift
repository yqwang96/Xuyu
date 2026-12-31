import Foundation

public enum Activity: String, Codable, CaseIterable, Identifiable, Sendable {
    case work, commute, life, meal, study, exercise, leisure, sleep, untracked

    public var id: String { rawValue }
    public static let buttons = allCases.filter { $0 != .untracked }
    public var title: String {
        switch self {
        case .work: "工作"
        case .commute: "通勤"
        case .life: "生活"
        case .meal: "用餐"
        case .study: "学习"
        case .exercise: "运动"
        case .leisure: "娱乐"
        case .sleep: "睡眠"
        case .untracked: "未记录"
        }
    }
    public var symbol: String {
        switch self {
        case .work: "briefcase.fill"
        case .commute: "tram.fill"
        case .life: "house.fill"
        case .meal: "fork.knife"
        case .study: "book.fill"
        case .exercise: "figure.run"
        case .leisure: "headphones"
        case .sleep: "moon.stars.fill"
        case .untracked: "pause.circle"
        }
    }
    public var examples: [String] {
        switch self {
        case .work: ["研发", "会议", "产品", "管理", "现场", "指导学生"]
        case .commute: ["上班", "下班", "出差"]
        case .life: ["家务", "购物", "家人", "洗漱"]
        case .meal: ["早餐", "午餐", "晚餐"]
        case .study: ["读论文", "写作", "技术学习"]
        case .exercise: ["散步", "跑步", "健身"]
        case .leisure: ["游戏", "视频", "社交"]
        case .sleep: ["夜间", "午休"]
        case .untracked: []
        }
    }
}

public enum Device: String, Codable, Sendable {
    case mac, phone, shortcut
    public var title: String {
        switch self { case .mac: "Mac"; case .phone: "iPhone"; case .shortcut: "快捷指令" }
    }
    public static var current: Self {
        #if os(iOS)
        .phone
        #else
        .mac
        #endif
    }
}

public enum Place: String, Codable, CaseIterable, Identifiable, Sendable {
    case home, office
    public var id: String { rawValue }
    public var title: String { self == .home ? "家" : "公司" }
    public var other: Self { self == .home ? .office : .home }
}

public enum Boundary: String, Codable, CaseIterable, Sendable {
    case leaveHome, enterOffice, leaveOffice, enterHome
    public var location: Place { self == .leaveHome || self == .enterHome ? .home : .office }
    public var leaving: Bool { self == .leaveHome || self == .leaveOffice }
    public var title: String {
        switch self {
        case .leaveHome: "离开家"
        case .enterOffice: "到达公司"
        case .leaveOffice: "离开公司"
        case .enterHome: "到家"
        }
    }
}

public struct Span: Codable, Equatable, Sendable, Identifiable {
    public var start: Date
    public var end: Date
    public var activity: Activity
    public var note: String
    public var id: Date { start }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public init(_ activity: Activity, from start: Date, to end: Date, note: String = "") {
        self.start = start
        self.end = end
        self.activity = activity
        self.note = note
    }
    public func overlaps(_ other: Span) -> Bool { end > other.start && start < other.end }
    public func clipped(to from: Date, _ until: Date) -> Self? {
        let lo = max(from, start), hi = min(end, until)
        guard lo < hi else { return nil }
        return Self(activity, from: lo, to: hi, note: note)
    }
}

/// An event is immutable. Corrections, confirmations and undo actions are new events.
/// A phone can record without seeing the previous Mac event or waking the Mac.
public struct Entry: Codable, Sendable, Equatable, Identifiable {
    public enum Action: Codable, Sendable, Equatable {
        case change(Activity, note: String)
        case edit([Span], suggestion: String?, after: Activity? = nil)
        case boundary(Boundary)
        case dismiss(String)
        case undo(String)
    }
    public let id: String
    public let timestamp: Date
    public let source: Device
    public let action: Action
    /// Only an intentional edit of a window already present on screen may
    /// overwrite it. A remote event received later is an independent start.
    /// Store IDs only. For resizing an interval, distinguish the user's
    /// activity from the neighbouring fragments filled by revision(of:to:).
    struct EditContext: Codable, Sendable, Equatable {
        let seen: [String]
        let selected: Int?
    }
    let context: EditContext?

    public init(_ action: Action, at date: Date = Date(), source: Device = .current,
                id: String = UUID().uuidString, observing history: [Entry] = [], selectedPart: Int? = nil) {
        self.id = id
        // Store whole milliseconds so encoding and decoding never change event ordering or equality.
        self.timestamp = date.toMilliseconds
        self.source = source
        if case let .edit(parts, suggestion, after) = action {
            let rounded = parts.map { Span($0.activity, from: $0.start.toMilliseconds, to: $0.end.toMilliseconds, note: $0.note) }
            self.action = .edit(rounded, suggestion: suggestion, after:after)
            let seen = Self.observedIDs(in: rounded, on: source, seeing: history)
            let index = rounded.count > 1 ? selectedPart : nil
            context = seen.isEmpty && index == nil ? nil : EditContext(seen: seen, selected: index)
        } else {
            self.action = action
            context = nil
        }
    }
    private static func observedIDs(in parts: [Span], on device: Device, seeing history: [Entry]) -> [String] {
        guard let start = parts.first?.start, let end = parts.last?.end, !history.isEmpty else { return [] }
        var ids = Set<String>()
        var preceding: Entry?
        var arrivals = [(Date, String)]()
        for entry in history where entry.source != device {
            switch entry.action {
            case .change:
                if entry.timestamp >= start && entry.timestamp < end { ids.insert(entry.id) }
                if entry.timestamp < start, preceding.map({ Self.order($0, entry) }) ?? true { preceding = entry }
            case .edit(let spans, _, let after):
                if spans.contains(where: { $0.start < end && start < $0.end }) { ids.insert(entry.id) }
                if after != nil, let arrival = spans.last?.end, arrival < end { arrivals.append((arrival, entry.id)) }
            default: continue
            }
        }
        if let preceding { ids.insert(preceding.id) }
        // A trip may later be cut. Do not lose the last real tap because
        // a proposed arrival was newer but did not actually take effect.
        for (time, id) in arrivals where time >= (preceding?.timestamp ?? .distantPast) { ids.insert(id) }
        return ids.sorted()
    }

    // An older reader can round-trip an event without its optional context.
    // Never let that sparse copy erase information, nor mask a payload collision.
    func matchesPayload(_ other: Entry) -> Bool {
        id == other.id && source == other.source && timestamp == other.timestamp && action == other.action
    }
    public static func order(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.timestamp != rhs.timestamp { return lhs.timestamp < rhs.timestamp }
        // A manually created native event wins an exact tie with a shortcut.
        if (lhs.source == .shortcut) != (rhs.source == .shortcut) { return lhs.source == .shortcut }
        return lhs.id < rhs.id
    }
    public var reversible: Bool {
        switch action { case .change, .edit, .dismiss: true; default: false }
    }
    public var actionTitle: String {
        switch action {
        case .change(let activity,_): "切换至" + activity.title
        case .edit(_,let suggestion,_): suggestion == nil ? "修改时段" : "确认通勤"
        case .dismiss: "忽略建议"
        case .boundary(let b): b.title
        case .undo: "撤销"
        }
    }

    public func validate() throws {
        guard !id.isEmpty, id.utf8.count <= 192,
              (-62135596800...253402300799).contains(timestamp.timeIntervalSince1970) else { throw LedgerError.badData }
        if let context {
            guard case .edit(let parts, let hint, _) = action,
                  context.seen.allSatisfy({ !$0.isEmpty && $0 != id && $0.utf8.count <= 192 }),
                  Set(context.seen).count == context.seen.count else { throw LedgerError.badData }
            if let index = context.selected, hint != nil || !parts.indices.contains(index) { throw LedgerError.badData }
        }
        switch action {
        case .edit(let parts, let hint,let after):
            guard after == nil || hint != nil else { throw LedgerError.invalidPeriod }
            guard (1...12).contains(parts.count), (hint?.count ?? 0) <= 500 else { throw LedgerError.invalidPeriod }
            var previous = Date.distantPast
            for part in parts {
                guard part.start >= previous, part.end > part.start, part.end <= timestamp,
                      part.note.count <= 120, part.duration <= 8 * 86400 else { throw LedgerError.invalidPeriod }
                previous = part.end
            }
        case .change(_, let note):
            guard note.count <= 120 else { throw LedgerError.noteLength }
        case .undo(let target):
            guard !target.isEmpty, target != id, target.count <= 192 else { throw LedgerError.badData }
        case .dismiss(let hint):
            guard !hint.isEmpty, hint.count <= 500 else { throw LedgerError.badData }
        case .boundary: break
        }
    }
}

public enum LedgerError: LocalizedError {
    case invalidPeriod, invalidStop, noteLength, badData, conflict, missingFolder, localRead, staleSuggestion, noPeriod, overlappingActivity
    public var errorDescription: String? {
        switch self {
        case .invalidPeriod: "请检查起止时间。结束需晚于开始，且不能晚于现在。"
        case .invalidStop: "中途办事需要在通勤时段内，且要留出通勤时间。"
        case .noteLength: "备注最多 120 个字。"
        case .badData: "记录格式不正确，已保留原件。"
        case .conflict: "发现内容不同的同名记录，暂停合并以保护原件。"
        case .missingFolder: "无法访问同步文件夹。请在设备设置中重新选择。"
        case .localRead: "本地时间账本读取失败，已暂停写入，原件未被覆盖。"
        case .staleSuggestion: "这段时间已有新记录，请检查最新时间线。"
        case .overlappingActivity: "所选时段中途切换过活动。请缩短通勤范围，或在时间线中分段补记。"
        case .noPeriod: "这个时段还没有可记录的时间。"
        }
    }
}

public extension Date {
    var toMilliseconds: Date {
        Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000)
    }
    var startOfMinute: Date { Date(timeIntervalSince1970: floor(timeIntervalSince1970 / 60) * 60) }
}

public enum TimeText {
    public static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
    public static func stopwatch(_ seconds: TimeInterval, precise: Bool = false) -> String {
        let n = Int(max(0, seconds))
        let hm = String(format: "%02d:%02d", n / 3600, n / 60 % 60)
        return precise ? hm + String(format: ":%02d", n % 60) : hm
    }
    public static func length(_ seconds: TimeInterval, compact: Bool = false) -> String {
        let minutes = Int(max(0,seconds)) / 60
        if minutes == 0 && seconds > 0 { return "不足1分" }
        if minutes < 60 { return "\(minutes)分" + (compact ? "" : "钟") }
        let h = compact ? "时" : "小时"
        return "\(minutes / 60)" + h + (minutes % 60 > 0 ? "\(minutes % 60)分" : "")
    }
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.month,.day,.weekday], from: date)
        let week = ["日","一","二","三","四","五","六"][(c.weekday ?? 1)-1]
        return "\(c.month ?? 1)月\(c.day ?? 1)日  周\(week)"
    }
}
