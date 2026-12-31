import Foundation
import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

@MainActor
final class TimeStore: ObservableObject {
    #if DEBUG && targetEnvironment(simulator)
    static let shared: TimeStore = {
        if let screen = ProcessInfo.processInfo.environment["XUYU_DESIGN"], Acceptance.simulatorRoot == nil {
            if ["timeline", "review", "reviewEmpty", "blank"].contains(screen) {
                return pageExample(screen)
            }
            let calendar = Calendar.current
            let initial = calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 8, minute: 40))!
            let previousDay = calendar.date(byAdding: .day, value: -1, to: Date())!
            let now = initial <= Date() ? initial : calendar.date(bySettingHour: 8, minute: 40, second: 0, of: previousDay)!
            if screen == "devices" || screen == "offline" {
                let model = TimeStore(example: Ledger([], now: now))
                model.sampleConnection(enabled: screen == "devices",
                    warning: screen == "devices" ? "iCloud 尚未上传 · 未能访问你的 iCloud 账户。请检查网络和账户设置。" : nil,
                    check: screen == "devices" ? now.addingTimeInterval(-31320) : nil)
                model.page = 3
                return model
            }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("XuyuEditor-" + UUID().uuidString)
            let model = TimeStore(isolatedDirectory: dir)
            if screen == "overnight" {
                let midnight = calendar.startOfDay(for: now)
                model.selectedDay = midnight
                model.editor = EditorRequest(Span(.sleep, from: midnight.addingTimeInterval(-1320),
                                                    to: midnight.addingTimeInterval(-120)))
                return model
            }
            if screen == "handoff" {
                let base = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date()))!
                do {
                    try model.receive(Transfer(entries: TimeStore.handoffExample(day: base)))
                    model.selectedDay = base
                } catch { model.message = error.localizedDescription }
                return model
            }
            if screen == "brief" {
                do {
                    try model.record(.change(.work, note: "研发"), at: now.addingTimeInterval(-3600))
                    model.selectedDay = now
                    model.editor = EditorRequest(Span(.commute, from: now.addingTimeInterval(-180), to: now))
                } catch { model.message = error.localizedDescription }
                return model
            }
            if screen == "journey" || screen == "shortTrip" {
                // Use the most recent complete morning so both boundaries are
                // on one day and the suggestion is inside the seven-day window.
                let today = calendar.date(bySettingHour: 8, minute: 40, second: 0, of: Date())!
                let arrival = today <= Date() ? today : calendar.date(byAdding: .day, value: -1, to: today)!
                do {
                    try model.record(.change(.life, note: ""), at: arrival.addingTimeInterval(-3600))
                    try model.mark(.leaveHome, at: arrival.addingTimeInterval(screen == "journey" ? -2700 : -180))
                    try model.mark(.enterOffice, at: arrival)
                    guard let hint = model.ledger.pending.first else { throw LedgerError.badData }
                    model.selectedDay = arrival
                    model.editor = EditorRequest(hint)
                } catch { model.message = error.localizedDescription }
                return model
            }
            model.selectedDay = now
            model.editor = EditorRequest(Span(.work, from: now.addingTimeInterval(-1800), to: now))
            return model
        }
        if let mode = ProcessInfo.processInfo.environment["XUYU_ANALYTICS"], Acceptance.simulatorRoot == nil {
            let example = AnalyticsExample.ledger
            let store = TimeStore(example: ["empty", "demo"].contains(mode) ? Ledger([], now: example.now, calendar: example.calendar) : example)
            store.page = 1
            return store
        }
        return TimeStore(isolatedDirectory:Acceptance.simulatorRoot?.appendingPathComponent("PhoneJournal"))
    }()
    #else
    static let shared = TimeStore()
    #endif
    let nearby = NearbyBridge()

    @Published private(set) var ledger: Ledger
    @Published private(set) var syncing = false
    @Published private(set) var enabled = false
    @Published private(set) var syncNote: String?
    @Published private(set) var pendingUpload = 0
    @Published private(set) var lastExchange: Date?
    @Published private(set) var check: Date?
    @Published private(set) var connectionName = ""
    @Published private(set) var localFailure: String?
    @Published var message: String?
    @Published var page = 0
    @Published var selectedDay: Date = Date()
    @Published var editor: EditorRequest?
    var onSuggestion: ((Journey) -> Void)?
    var onRefresh: (() -> Void)?
    private var journal: Journal?
    private var folder: URL?
    var connectedFolder: URL? { folder }
    private var repeatSync = false
    private var worker: Task<ExchangeResult,Error>?
    private var stall: Task<Void,Never>?
    private var epoch = UUID()
    private var timer: Timer?
    private let defaults: UserDefaults
    let isExample: Bool
    let isIsolated: Bool

    #if DEBUG
    /// Both platforms render the same fixtures with no journal or cloud access.
    static func pageExample(_ name: String) -> TimeStore {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 29))!
        func at(_ hour: Int, _ minute: Int) -> Date {
            day.addingTimeInterval(Double(hour * 3600 + minute * 60))
        }
        func tap(_ h: Int, _ m: Int, _ kind: Activity, _ note: String = "") -> Entry {
            Entry(.change(kind, note: note), at: at(h, m), source: .mac)
        }
        let review = name == "review"
        var rows = [tap(0, 0, .sleep), tap(6, 50, .life), tap(7, 30, .meal, "早餐"),
                    tap(7, 55, .commute, "上班"), tap(8, 40, .work, "产品"),
                    tap(12, 0, .meal, "午餐"), tap(12, 35, .exercise, "散步"),
                    tap(13, 0, .study, "读论文"), tap(13, 30, .work, "研发")]
        if review {
            rows += [tap(10, 10, .untracked), tap(10, 30, .work, "会议"),
                     tap(16, 15, .untracked), tap(16, 30, .work, "研发"),
                     Entry(.boundary(.leaveOffice), at: at(18, 5), source: .phone),
                     Entry(.boundary(.enterHome), at: at(18, 50), source: .phone)]
        }
        let model = TimeStore(example: Ledger(name == "blank" ? [] : rows, now: review ? at(19, 10) : at(15, 6), calendar: cal))
        model.page = review || name == "reviewEmpty" ? 2 : 0
        model.sampleConnection(enabled: false)
        return model
    }

    static func handoffExample(day: Date) -> [Entry] {
        func at(_ h: Int, _ m: Int = 0) -> Date {
            Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: day)!
        }
        let shift = Span(.work, from: at(9), to: at(12), note: "研发")
        let ride = Span(.commute, from: at(10, 30), to: at(11), note: "出差")
        return [Entry(.edit([shift], suggestion: nil), at: at(16), source: .mac),
                Entry(.edit([ride], suggestion: nil), at: at(13), source: .phone)]
    }

    /// In-memory UI fixtures only. Never open the user's cloud directory.
    func sampleConnection(enabled: Bool = true, warning: String? = nil, check: Date? = nil) {
        guard isExample else { return }
        self.enabled = enabled
        self.syncNote = warning
        self.check = check
        connectionName = enabled ? "Xuyu" : ""
        lastExchange = enabled && warning == nil ? ledger.now : nil
    }
    #endif

    var lastPhoneEvent: Entry? {
        ledger.entries.last(where: { $0.source == .phone || $0.source == .shortcut })
    }
    var lastOther: Entry? {
        ledger.entries.last(where: { $0.source != Device.current })
    }
    var syncLabel: String {
        if localFailure != nil { return "本地读取异常" }
        if !enabled {
            if nearby.active {
                if let last = nearby.last { return "附近同步 " + TimeText.clock(last) }
                return "等待附近设备"
            }
            return "仅本机"
        }
        if syncNote == DriveExchange.quotaWarning { return "iCloud 空间已满" }
        if syncNote != nil { return "同步待检查" }
        if pendingUpload > 0 { return "等待云盘上传" }
        if syncing { return "正在读写云盘" }
        if let time = lastExchange { return "云盘读写 " + TimeText.clock(time) }
        return "等待云盘"
    }
    var isToday: Bool { Calendar.current.isDate(selectedDay, inSameDayAs: ledger.now) }

    init(example: Ledger? = nil, isolatedDirectory: URL? = nil) {
        isExample = example != nil
        isIsolated = isolatedDirectory != nil || example != nil
        ledger = example ?? Ledger([])
        defaults = isIsolated ? (UserDefaults(suiteName: "xuyu-preview-" + UUID().uuidString) ?? .standard) : .standard
        if let example {
            selectedDay = example.now
            lastExchange = example.now
            enabled = true
            connectionName = "示例"
            return
        }
        do {
            let directory = try isolatedDirectory ?? FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Xuyu",isDirectory:true)
            let disk = try Journal(directory: directory)
            self.journal = disk
            ledger = Ledger(disk.archive.entries)
        } catch {
            localFailure = error.localizedDescription
            message = error.localizedDescription
            return
        }
        if isIsolated { return }
        enabled = defaults.object(forKey: "driveOn") as? Bool ?? Self.defaultDriveAvailable
        if enabled {
            do { try prepareFolder() } catch { syncNote = error.localizedDescription }
        }
    }

    private static var defaultDriveAvailable: Bool {
        #if os(macOS)
        FileManager.default.fileExists(atPath: DriveExchange.shortcutsFolder.deletingLastPathComponent().path)
        #else
        false
        #endif
    }

    func start() {
        guard !isExample, timer == nil else { return }
        nearby.bind(self)
        refresh()
        synchronize()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh(); self?.synchronize() }
        }
    }

    func refresh() {
        guard let journal else { return }
        let followsToday = isToday
        ledger = Ledger(journal.archive.entries)
        if followsToday && !isToday { selectedDay = ledger.now }
        onRefresh?()
    }

    func showToday(_ index: Int = 0) { selectedDay = ledger.now; page = index }

    func switchTo(_ activity: Activity, note: String = "") {
        // Write even if this device still shows the chosen activity. An unseen
        // offline change on the other device can belong between these taps.
        do { try record(.change(activity, note: note)) } catch { message = error.localizedDescription }
    }
    func undo() {
        guard let last = ledger.lastAction else { return }
        do { try record(.undo(last.id)) } catch { message = error.localizedDescription }
    }
    func ignore(_ suggestion: Journey) {
        dismissSuggestion(suggestion.id)
    }
    func dismissSuggestion(_ id: String) {
        do { try record(.dismiss(id)) } catch { message = error.localizedDescription }
    }
    func confirm(_ hint: Journey) {
        do {
            try accept(hint, start: hint.start, end: hint.end, stop: nil, note: hint.original == .commute ? ledger.current.note : "", after:hint.afterArrival)
        } catch { message = error.localizedDescription }
    }
    func accept(_ hint: Journey, start: Date, end: Date, stop: DateInterval?, note: String, after:Activity?) throws {
        guard ledger.pending.contains(hint) else { throw LedgerError.staleSuggestion }
        guard !ledger.entries.contains(where: { event in
            if case .change = event.action { return start.toMilliseconds < event.timestamp && event.timestamp < end.toMilliseconds }
            return false
        }) else { throw LedgerError.overlappingActivity }
        let parts = try Journey.pieces(start: start, end: end, stop: stop, note: note)
        try record(.edit(parts, suggestion: hint.id, after:after))
    }
    func assign(_ span: Span, over original: Span?, observing history: [Entry]? = nil) throws {
        let snapshot = Ledger(journal?.archive.entries ?? [],now:.now)
        if let original {
            let pieces = snapshot.intervals(from: original.start, to: original.end)
            guard pieces.count == 1 && pieces[0] == original else { throw LedgerError.staleSuggestion }
        }
        let parts = try snapshot.revision(of: original, to: span)
        try record(.edit(parts, suggestion: nil), observing: history, selectedPart: parts.firstIndex(of: span))
    }
    func mark(_ boundary: Boundary, at date: Date = Date()) throws {
        if let recent = ledger.entries.last(where: {
            if case .boundary = $0.action {return true}; return false
        }),recent.action == .boundary(boundary),abs(date.timeIntervalSince(recent.timestamp)) < 90 { return }
        try record(.boundary(boundary), at:date)
    }
    func exportEntries() throws -> Transfer {
        guard let journal else { throw LedgerError.localRead }
        return Transfer(entries:journal.archive.entries)
    }
    func preview(_ transfer: Transfer) throws -> Int {
        guard var copy = journal?.archive else { throw LedgerError.localRead }
        return try copy.merge(transfer.entries)
    }
    @discardableResult
    func receive(_ transfer: Transfer, importedFile: Bool = false) throws -> Int {
        guard journal != nil else { throw LedgerError.localRead }
        let prior = Set(ledger.pending.map(\.id))
        let added = try journal?.append(transfer.entries,local:importedFile) ?? 0
        if added > 0 {
            refresh()
            if let hint = ledger.pending.first(where:{ !prior.contains($0.id) }) { onSuggestion?(hint) }
            if importedFile { synchronize() }
        }
        return added
    }
    func record(_ action: Entry.Action, at date: Date = Date(), observing history: [Entry]? = nil,
                selectedPart: Int? = nil) throws {
        guard journal != nil else { throw LedgerError.localRead }
        let prior = Set(ledger.pending.map(\.id))
        let event = Entry(action, at: date, observing: history ?? ledger.entries, selectedPart: selectedPart)
        try journal?.append([event],local:true)
        refresh()
        if case .boundary = action, let fresh = ledger.pending.first(where:{ !prior.contains($0.id) }) {
            onSuggestion?(fresh)
        }
        synchronize()
    }

    private func prepareFolder() throws {
        if let bookmark = defaults.data(forKey: "driveFolder") {
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options:[.withoutUI],relativeTo:nil,bookmarkDataIsStale:&stale)
            if stale { try savePermission(url) }
            folder = url
        } else {
            #if os(macOS)
            guard Self.defaultDriveAvailable else { throw LedgerError.missingFolder }
            folder = DriveExchange.shortcutsFolder
            try FileManager.default.createDirectory(at: DriveExchange.shortcutsFolder, withIntermediateDirectories:true)
            #else
            throw LedgerError.missingFolder
            #endif
        }
        if let folder { connectionName = folder.lastPathComponent }
    }
    private func savePermission(_ url: URL) throws {
        let security = url.startAccessingSecurityScopedResource()
        defer { if security { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options:[.minimalBookmark], includingResourceValuesForKeys:nil,relativeTo:nil)
        defaults.set(bookmark,forKey:"driveFolder")
    }
    func connect(_ url: URL) {
        do {
            guard url.lastPathComponent == DriveExchange.folderName else {
                message = "请选择 iCloud 云盘 → 快捷指令 → Xuyu 文件夹。"
                return
            }
            try savePermission(url)
            setDrive(true)
        } catch { message = error.localizedDescription }
    }
    func setDrive(_ yes: Bool) {
        worker?.cancel(); worker = nil
        stall?.cancel(); stall = nil
        epoch = UUID()
        enabled = yes
        defaults.set(yes,forKey:"driveOn")
        folder = nil; syncNote = nil; lastExchange = nil; check = nil
        pendingUpload = 0
        syncing = false; repeatSync = false
        if yes {
            do { try prepareFolder(); synchronize() }
            catch { syncNote = error.localizedDescription }
        }
    }

    func synchronize() {
        nearby.poll()
        guard enabled, !isExample, let archive = journal?.archive else { return }
        if syncing { repeatSync = true; return }
        if folder == nil {
            do { try prepareFolder() } catch { syncNote = error.localizedDescription; return }
        }
        guard let url = folder else { return }
        let epoch = epoch
        syncing = true
        stall = Task { [weak self] in
            try? await Task.sleep(nanoseconds:10_000_000_000)
            guard !Task.isCancelled,let self,self.syncing,self.epoch == epoch,self.syncNote == nil else { return }
            self.syncNote = "仍在等待云盘访问。请检查系统的访问提示，或重新选择「快捷指令 → Xuyu」。本地计时不受影响。"
        }
        let job = Task.detached(priority:.utility) {
            try Task.checkCancellation()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try DriveExchange.run(directory:url,local:archive,publishToday:Device.current == .mac)
        }
        worker = job
        Task {
            defer {
                if epoch == self.epoch {
                    stall?.cancel(); stall = nil; worker = nil
                    syncing = false
                    if repeatSync { repeatSync = false; synchronize() }
                }
            }
            do {
                let result = try await job.value
                guard epoch == self.epoch else { return }
                let prior = Set(ledger.pending.map(\.id))
                let count = try journal?.append(result.received,local:false) ?? 0
                if count > 0 {
                    refresh()
                    if let fresh = ledger.pending.first(where:{ !prior.contains($0.id) }) { onSuggestion?(fresh) }
                }
                check = result.latestCheck
                pendingUpload = result.pendingUpload
                syncNote = result.warnings.first
                if result.waiting > 0 && syncNote == nil { syncNote = "还有 \(result.waiting) 份云端文件正在下载。" }
                if syncNote == nil { lastExchange = .now }
            } catch {
                if epoch == self.epoch { syncNote = error.localizedDescription }
            }
        }
    }
}

struct EditorRequest: Identifiable {
    let id = UUID()
    var span: Span
    var original: Span?
    var journey: Journey?
    init(_ span: Span, replacing: Bool = false) {
        self.span = span
        if replacing { self.original = span }
    }
    init(_ hint: Journey) {
        span = Span(.commute,from:hint.start,to:hint.end)
        journey = hint
    }
    init(day: DayReport) {
        let end = day.until
        span = Span(.work,from:max(day.range.start,end.addingTimeInterval(-1800)).startOfMinute,to:end)
    }
}
