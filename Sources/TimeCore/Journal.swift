import Foundation

/// Local state has a single owner. Files on the drive are independent per device.
/// User data is never replaced by whichever snapshot happens to arrive last.
public struct Archive: Codable, Sendable {
    public var format = 1
    public let writer: UUID
    public private(set) var entries: [Entry]
    public private(set) var owned: Set<String>

    public init(writer: UUID = UUID()) {
        self.writer = writer
        self.entries = []
        self.owned = []
    }

    @discardableResult
    public mutating func merge(_ batch: [Entry], local: Bool = false) throws -> Int {
        guard !batch.isEmpty else { return 0 }
        var seen = Dictionary(uniqueKeysWithValues: entries.indices.map { (entries[$0].id, $0) })
        var fresh: [Entry] = []
        var enriched = [Int: Entry]()
        for incoming in batch {
            if let index = seen[incoming.id] {
                let existing = index < entries.count ? (enriched[index] ?? entries[index]) : fresh[index - entries.count]
                if existing == incoming { continue }
                guard existing.matchesPayload(incoming), existing.context == nil || incoming.context == nil
                    else { throw LedgerError.conflict }
                if incoming.context != nil {
                    try incoming.validate()
                    if index < entries.count { enriched[index] = incoming }
                    else { fresh[index - entries.count] = incoming }
                }
                continue
            }
            try incoming.validate()
            seen[incoming.id] = entries.count + fresh.count
            fresh.append(incoming)
        }
        // Commit only after validating the whole batch, including upgrades.
        for (index, entry) in enriched { entries[index] = entry }
        if !fresh.isEmpty {
            entries.append(contentsOf: fresh)
            entries.sort(by: Entry.order)
            if local { owned.formUnion(fresh.map(\.id)) }
        }
        return fresh.count + enriched.count
    }

    public func checked() throws -> Self {
        let ids = Set(entries.map(\.id))
        guard format == 1, ids.count == entries.count, owned.isSubset(of: ids) else { throw LedgerError.badData }
        for entry in entries { try entry.validate() }
        return self
    }
}

public enum Codec {
    public static func encode<T: Encodable>(_ item: T) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        enc.dateEncodingStrategy = .millisecondsSince1970
        return try enc.encode(item)
    }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .millisecondsSince1970
        return try dec.decode(type, from: data)
    }
}

public struct Journal {
    public let file: URL
    public private(set) var archive: Archive

    public init(directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("journal-v1.json")
        if fm.fileExists(atPath: file.path) {
            do {
                archive = try Codec.decode(Archive.self, from: Data(contentsOf: file)).checked()
            } catch { throw LedgerError.localRead }
        } else {
            archive = Archive()
            try Self.persist(archive, into: file)
        }
    }
    private static func persist(_ snapshot: Archive, into file: URL) throws {
        let data = try Codec.encode(snapshot)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
    }

    @discardableResult
    public mutating func append(_ data: [Entry], local: Bool) throws -> Int {
        var next = archive
        let count = try next.merge(data, local: local)
        if count != 0 {
            try Self.persist(next, into: file)
            archive = next
        }
        return count
    }
}

public struct Inbox: Sendable {
    public var records: [Entry] = []
    public var latestCheck: Date?
    public var rejected = 0

    /// Shortcuts append lines only. A repeated read, a conflict copy, or two
    /// imports of the same line all resolve to exactly the same event identity.
    public init(_ text: String) {
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{feff}")))
            guard !trimmed.isEmpty else { continue }
            let f = trimmed.components(separatedBy: "|")
            guard f.count == 3, f[0] == "SX1",
                  let time = precise.date(from: f[1]) ?? plain.date(from: f[1]) else {
                rejected += 1
                continue
            }
            if f[2] == "联通测试" { latestCheck = max(latestCheck ?? time, time); continue }
            let action: Entry.Action
            if let edge = Boundary.allCases.first(where: { $0.title == f[2] || $0.rawValue == f[2] }) {
                action = .boundary(edge)
            } else if let activity = Activity.allCases.first(where: { $0.title == f[2] || $0.rawValue == f[2] || ($0 == .untracked && f[2] == "暂停") }) {
                action = .change(activity, note: "")
            } else {
                rejected += 1
                continue
            }
            let key = "sc-\(Int64((time.timeIntervalSince1970 * 1000).rounded()))-" + f[2]
            records.append(Entry(action, at: time, source: .shortcut, id: key))
        }
    }
}

public struct ExchangeResult: Sendable {
    public var received: [Entry] = []
    public var sent = 0
    public var latestCheck: Date?
    public var warnings: [String] = []
    public var waiting = 0
    public var pendingUpload = 0
    public init() {}
}

public struct Packet: Codable, Sendable {
    public let format: Int
    public let device: UUID
    public let entries: [Entry]
    public init(device: UUID, entries: [Entry]) { format = 1; self.device = device; self.entries = entries }
}
