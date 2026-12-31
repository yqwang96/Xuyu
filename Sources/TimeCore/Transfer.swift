import Foundation

/// A portable copy contains immutable events only. No pairing key, file
/// bookmarks, location coordinates, app preferences or device registry.
public struct Transfer: Sendable {
    private struct FileContents: Codable { var xuyuFormat: Int; var entries: [Entry] }
    public static let maximumBytes = 12_000_000
    public let entries: [Entry]
    public let check: Date?

    public init(entries: [Entry]) {
        self.entries = entries
        self.check = nil
    }
    public init(data: Data, allowText: Bool = false) throws {
        guard !data.isEmpty, data.count <= Self.maximumBytes else { throw LedgerError.badData }
        if allowText, let text = String(data:data,encoding:.utf8),
           text.trimmingCharacters(in:.whitespacesAndNewlines.union(.init(charactersIn:"\u{feff}"))).hasPrefix("SX1|") {
            let inbox = Inbox(text)
            guard inbox.rejected == 0, !inbox.records.isEmpty || inbox.latestCheck != nil else { throw LedgerError.badData }
            self.entries = inbox.records
            self.check = inbox.latestCheck
        } else {
            guard let value = try? Codec.decode(FileContents.self,from:data),
                  value.xuyuFormat == 1 else { throw LedgerError.badData }
            self.entries = value.entries
            self.check = nil
        }
        var validated = Archive()
        try validated.merge(entries)
    }
    public func data() throws -> Data {
        let bytes = try Codec.encode(FileContents(xuyuFormat:1,entries:entries))
        guard bytes.count <= Self.maximumBytes else { throw LedgerError.badData }
        return bytes
    }
    public static func load(_ url: URL) throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let flags = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink != true,
              (flags.fileSize ?? 0) <= maximumBytes else { throw LedgerError.badData }
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<Transfer,Error>?
        coordinator.coordinate(readingItemAt:url,options:.withoutChanges,error:&error) { file in
            result = Result { try Transfer(data:Data(contentsOf:file),allowText:true) }
        }
        if let error { throw error }
        guard let result else { throw LedgerError.missingFolder }
        return try result.get()
    }
}
