import Foundation
import FileProvider

/// Run on a worker thread: file providers can take time to materialize a URL.
/// Never modify the phone's append-only inbox. Each native installation only
/// publishes its own events. Re-read all replicas, including any conflict copies.
public enum DriveExchange {
    public static let folderName = "Xuyu"
    public static let quotaWarning = "iCloud 空间已满，记录已留在本机。请腾出云盘空间，或使用附近同步或文件传递。"

    static func uploadWarning(_ error: Error) -> String {
        var current: NSError? = error as NSError
        for _ in 0..<6 {
            guard let cause = current else { break }
            if (cause.domain == NSFileProviderErrorDomain && cause.code == NSFileProviderError.insufficientQuota.rawValue)
                || (cause.domain == NSCocoaErrorDomain && cause.code == NSUbiquitousFileNotUploadedDueToQuotaError) {
                return quotaWarning
            }
            current = cause.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return "iCloud 尚未上传 · " + error.localizedDescription
    }

    private static func inspect(_ url: URL, into result: inout ExchangeResult) {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey,.ubiquitousItemIsUploadedKey,
            .ubiquitousItemUploadingErrorKey,.ubiquitousItemHasUnresolvedConflictsKey]
        guard let values = try? url.resourceValues(forKeys:keys), values.isUbiquitousItem == true else { return }
        if values.ubiquitousItemHasUnresolvedConflicts == true {
            result.warnings.append("云盘中存在冲突副本，请先保留所有版本。")
        }
        if let error = values.ubiquitousItemUploadingError {
            let reason = uploadWarning(error)
            if !result.warnings.contains(reason) {
                if reason == quotaWarning { result.warnings.insert(reason,at:0) }
                else { result.warnings.append(reason) }
            }
        } else if values.ubiquitousItemIsUploaded == false { result.pendingUpload += 1 }
    }

    #if os(macOS)
    public static var shortcutsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/iCloud~is~workflow~my~workflows/Documents", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }
    #endif

    public static func run(directory: URL, local: Archive, now: Date = .now, publishToday: Bool = false) throws -> ExchangeResult {
        var result = ExchangeResult()
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey,
                                         .ubiquitousItemHasUnresolvedConflictsKey, .fileSizeKey]
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else { throw LedgerError.missingFolder }
        inspect(directory,into:&result)
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        try Task.checkCancellation()
        var union = local
        let known = Dictionary(uniqueKeysWithValues:local.entries.map { ($0.id,$0) })
        var owned = Set(local.owned)
        let prefix = "sx1-" + local.writer.uuidString + "-"
        var sent: [String: Data] = [:]
        var protectedFiles = Set<String>()

        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            let raw = file.lastPathComponent
            let placeholder = raw.hasPrefix(".") && raw.hasSuffix(".icloud")
            let name = placeholder ? String(raw.dropFirst().dropLast(7)) : raw
            let isInbox = (name == "inbox.txt" || name.hasPrefix("inbox ") && name.hasSuffix(".txt"))
            let isPacket = name.hasPrefix("sx1-") && name.hasSuffix(".json")
            if name == "today.txt" && publishToday { inspect(file,into:&result) }
            guard isPacket || isInbox else { continue }
            do {
                let resources = try file.resourceValues(forKeys: keys)
                if resources.isSymbolicLink == true || resources.isRegularFile == false || (resources.fileSize ?? 0) > 12_000_000 {
                    throw LedgerError.badData
                }
                if placeholder || resources.ubiquitousItemDownloadingStatus == .notDownloaded {
                    result.waiting += 1
                    protectedFiles.insert(name)
                    try? fm.startDownloadingUbiquitousItem(at: directory.appendingPathComponent(name))
                    continue
                }
                inspect(file,into:&result)
                if resources.ubiquitousItemHasUnresolvedConflicts == true { protectedFiles.insert(name) }
                let bytes = try read(file)
                let events: [Entry]
                var isOwn = false
                if isInbox {
                    guard let text = String(data: bytes, encoding: .utf8) else { throw LedgerError.badData }
                    let inbox = Inbox(text)
                    if let stamp = inbox.latestCheck { result.latestCheck = max(result.latestCheck ?? stamp,stamp) }
                    if inbox.rejected > 0 { result.warnings.append("有 \(inbox.rejected) 行快捷指令记录无法识别，已保留原文。") }
                    events = inbox.records
                } else {
                    let packet = try Codec.decode(Packet.self, from: bytes)
                    guard packet.format == 1, name.hasPrefix("sx1-" + packet.device.uuidString + "-") else { throw LedgerError.badData }
                    events = packet.entries
                    isOwn = packet.device == local.writer
                }
                let incoming = events.filter { known[$0.id] != $0 }
                if try union.merge(incoming) > 0 { result.received.append(contentsOf: incoming) }
                if isOwn {
                    owned.formUnion(events.map(\.id))
                    sent[name] = bytes
                }
            } catch {
                protectedFiles.insert(name)
                result.warnings.append("\(name) · " + error.localizedDescription)
            }
        }

        // Never erase records already in a local replica, even after a restore.
        let ownEvents = union.entries.filter { owned.contains($0.id) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let groups = Dictionary(grouping: ownEvents) { entry -> String in
            let c = cal.dateComponents([.year, .month], from: entry.timestamp)
            return String(format: "%04d%02d", c.year!,c.month!)
        }
        for (month, entries) in groups {
            try Task.checkCancellation()
            let name = prefix + month + ".json"
            guard !protectedFiles.contains(name) else { continue }
            let packet = Packet(device: local.writer, entries: entries)
            let data = try Codec.encode(packet)
            guard sent[name] != data else { continue }
            do {
                try write(data, to: directory.appendingPathComponent(name), expecting: sent[name], packet: true)
                result.sent += 1
            } catch { result.warnings.append("写入记录失败 · " + error.localizedDescription) }
        }
        if publishToday {
            try Task.checkCancellation()
            let today = directory.appendingPathComponent("today.txt")
            let bytes = Data(todayText(ledger: Ledger(union.entries, now: now), check: result.latestCheck).utf8)
            do {
                let existing = fm.fileExists(atPath: today.path) ? try read(today) : nil
                if existing != bytes { try write(bytes, to: today, expecting: existing, packet: false) }
            } catch { result.warnings.append("更新手机摘要失败 · " + error.localizedDescription) }
        }
        return result
    }

    public static func todayText(ledger: Ledger, check: Date?) -> String {
        let report = ledger.day(ledger.now), calendar = ledger.calendar
        var lines = ["须臾 · \(TimeText.day(ledger.now,calendar: calendar))", "Mac 快照  \(TimeText.clock(ledger.now,calendar: calendar))"]
        if let start = ledger.current.start {
            lines.append("当前  \(ledger.current.activity.title)  ·  \(TimeText.clock(start, calendar: calendar)) 开始")
        }
        lines.append("")
        for item in Activity.allCases where report[item] > 0 {
            lines.append("\(item.title)    \(TimeText.length(report[item]))")
        }
        if ledger.reviewCount > 0 { lines.append("\n有 \(ledger.reviewCount) 段通勤待核对") }
        if let check { lines.append("\n已收到联通测试  \(TimeText.day(check,calendar:calendar)) \(TimeText.clock(check,calendar: calendar))") }
        return lines.joined(separator: "\n")
    }

    private static func read(_ url: URL) throws -> Data {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var response: Result<Data, Error>?
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { source in
            response = Result {
                guard (try source.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true else { throw LedgerError.badData }
                return try Data(contentsOf: source)
            }
        }
        if let error { throw error }
        guard let response else { throw LedgerError.missingFolder }
        return try response.get()
    }

    private static func write(_ data: Data, to url: URL, expecting: Data?, packet: Bool) throws {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var response: Result<Void, Error>?
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error) { target in
            response = Result {
                if FileManager.default.fileExists(atPath: target.path) {
                    let flags = try target.resourceValues(forKeys: [.isSymbolicLinkKey,.ubiquitousItemHasUnresolvedConflictsKey])
                    guard flags.isSymbolicLink != true else { throw LedgerError.badData }
                    guard flags.ubiquitousItemHasUnresolvedConflicts != true else { throw LedgerError.conflict }
                    let previous = try Data(contentsOf: target)
                    guard previous == expecting else { throw LedgerError.conflict }
                    if !packet, !previous.isEmpty && !previous.starts(with: "须臾 · ".utf8) { throw LedgerError.conflict }
                } else if expecting != nil { throw LedgerError.conflict }
                try Task.checkCancellation()
                try data.write(to: target, options: .atomic)
            }
        }
        if let error { throw error }
        guard let response else { throw LedgerError.missingFolder }
        return try response.get()
    }
}
