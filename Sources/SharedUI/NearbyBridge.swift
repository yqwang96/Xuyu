import Foundation
import SwiftUI
import Security
#if SWIFT_PACKAGE
import TimeCore
#endif

/// Pairing is opt-in. Store only a device-local, non-synchronizable credential.
private enum LocalPair {
    private static var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "com.bephdwyq.Xuyu") + ".nearby",
         kSecAttrAccount as String:"XuyuLocalLink"]
    }
    static func read() throws -> PairCode {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result) == errSecSuccess,
              let data = result as? Data,let item = PairCode(text:String(decoding:data,as:UTF8.self)) else {
            throw NearbyError.storage
        }
        return item
    }
    static func store(_ code: PairCode) throws {
        let fields: [String:Any] = [kSecValueData as String:Data(code.text.utf8),
                                    kSecAttrLabel as String:"须臾 · 附近同步"]
        var item = query.merging(fields,uniquingKeysWith:{ $1 })
        #if os(iOS)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        let result = SecItemAdd(item as CFDictionary,nil)
        if result == errSecDuplicateItem {
            guard SecItemUpdate(query as CFDictionary,fields as CFDictionary) == errSecSuccess else { throw NearbyError.storage }
        } else if result != errSecSuccess { throw NearbyError.storage }
    }
    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw NearbyError.storage }
    }
}

@MainActor final class NearbyBridge: ObservableObject {
    @Published private(set) var code: PairCode?
    @Published private(set) var accepting = false
    @Published private(set) var exchanging = false
    @Published private(set) var last: Date?
    @Published private(set) var notice: String?
    @Published private(set) var active = false
    private weak var store: TimeStore?
    private var link: NearbyLink?
    private var needsAnotherRound = false
    private let preference = "xuyu.nearby.enabled"

    func bind(_ store:TimeStore) {
        guard self.store == nil else { return }
        self.store = store
        let transport = NearbyLink(snapshot:{ [weak store] in
            guard let store else { throw NearbyError.idle }
            return try store.exportEntries()
        },receive:{ [weak store] data in
            guard let store else { throw NearbyError.idle }
            try store.receive(data)
        })
        link = transport
        transport.onListening = { [weak self] in
            self?.accepting = true
            self?.notice = nil
        }
        transport.onResult = { [weak self,weak store] result in
            guard let self else { return }
            exchanging = false
            switch result {
            case .failure(let error):
                notice = error.localizedDescription
                needsAnotherRound = false
            case .success:
                last = .now
                notice = nil
                store?.objectWillChange.send()
                if needsAnotherRound { needsAnotherRound = false; poll() }
            }
        }
        guard !store.isIsolated,UserDefaults.standard.bool(forKey:preference) else { return }
        active = true
        do { try use(LocalPair.read()) } catch { notice = error.localizedDescription }
    }

    private func use(_ new: PairCode) throws {
        link?.stop()
        code = new; accepting = false; last = nil; notice = nil; exchanging = false
        needsAnotherRound = false
        active = true
        #if os(macOS)
        try link?.serve(new)
        #else
        poll()
        #endif
    }
    func enable(_ incoming: PairCode) {
        guard let store, !store.isIsolated, store.localFailure == nil else { return }
        do {
            try LocalPair.store(incoming)
            UserDefaults.standard.set(true,forKey:preference)
            try use(incoming)
            store.objectWillChange.send()
        } catch { notice = error.localizedDescription }
    }
    func disable() {
        link?.stop()
        active = false; accepting = false; exchanging = false; notice = nil; last = nil; code = nil
        needsAnotherRound = false
        UserDefaults.standard.set(false,forKey:preference)
        do { try LocalPair.remove() } catch { notice = "已停止附近同步，但钥匙串中的配对码未能移除。" }
        store?.objectWillChange.send()
    }
    func poll() {
        guard active,let code,let link else { return }
        #if os(iOS)
        if link.busy { needsAnotherRound = true; return }
        exchanging = true
        link.sync(code)
        #else
        if !link.listening {
            accepting = false
            do { try link.serve(code) } catch { notice = error.localizedDescription }
        }
        #endif
    }

    #if DEBUG
    /// Only available to isolated app regression runs. Never enters Keychain.
    func test(_ pair:PairCode,port:UInt16? = nil) throws {
        guard store?.isIsolated == true, let link else { throw NearbyError.idle }
        if let port { link.sync(pair,loopbackPort:port) }
        else { try link.serve(pair,loopbackOnly:true) }
    }
    var testPort: UInt16? { accepting ? link?.boundPort : nil }
    #endif
}
