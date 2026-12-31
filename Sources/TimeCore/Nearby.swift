import Foundation
import CryptoKit
import Security
@preconcurrency import Network

/// A public, random Bonjour label and an independent, private 256-bit TLS key.
/// The key is never included in the service announcement, logs or time records.
public struct PairCode: Equatable, Sendable {
    public static let kind = "_xuyu-time._tcp"
    public let name: String
    fileprivate let key: Data
    public init() {
        name = String(UUID().uuidString.prefix(8))
        key = SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) }
    }
    public var text: String { "XY1." + name + "." + key.base64EncodedString() }
    public init?(text: String) {
        let parts = text.trimmingCharacters(in:.whitespacesAndNewlines).components(separatedBy:".")
        guard parts.count == 3, parts[0] == "XY1", parts[1].utf8.count == 8,
              parts[1].utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) }),
              parts[2].utf8.count == 44, let secret = Data(base64Encoded:parts[2]), secret.count == 32 else { return nil }
        self.name = parts[1]
        self.key = secret
    }
    fileprivate var service: String { "Xuyu-" + name }
    fileprivate func parameters() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let psk = key.withUnsafeBytes { DispatchData(bytes:$0) }
        let identity = Data(service.utf8).withUnsafeBytes { DispatchData(bytes:$0) }
        sec_protocol_options_add_pre_shared_key(options,psk as __DispatchData,identity as __DispatchData)
        // Configure the same PSK-only authenticated transport on both ends.
        sec_protocol_options_append_tls_ciphersuite(options,tls_ciphersuite_t(rawValue:TLS_PSK_WITH_AES_128_GCM_SHA256)!)
        sec_protocol_options_set_min_tls_protocol_version(options,.TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options,.TLSv12)
        let params = NWParameters(tls:tls,tcp:NWProtocolTCP.Options())
        params.prohibitedInterfaceTypes = [.cellular]
        params.includePeerToPeer = false
        return params
    }
}

public enum NearbyError: LocalizedError {
    case invalidCode, idle, unreachable, timeout, transfer, storage
    public var errorDescription: String? {
        switch self {
        case .invalidCode: "配对码无效，请重新扫描 Mac 上的二维码。"
        case .idle: "附近同步尚未开启。"
        case .unreachable: "未连接。请检查配对码、同一局域网及两端的本地网络权限。"
        case .timeout: "尚未找到另一端。请唤醒 Mac，确认两端已打开须臾。"
        case .transfer: "附近传输中断，已保存的记录会在下次重新核对。"
        case .storage: "无法保存配对设置，未开启附近同步。"
        }
    }
}

/// One authenticated round trip at a time. The phone initiates. Each device
/// commits the merged ledger before it acknowledges. A failed exchange can
/// be repeated without duplicating the entries either side already persisted.
@MainActor public final class NearbyLink {
    public var onListening: (() -> Void)?
    public var onResult: ((Result<Void,Error>) -> Void)?
    private let snapshot: () throws -> Transfer
    private let receive: (Transfer) throws -> Void
    private var listener: NWListener?
    private var channel: NWConnection?
    private var timeout: Task<Void,Never>?
    private var session = UUID()
    public var busy: Bool { channel != nil }
    public var boundPort: UInt16? { listener?.port?.rawValue }
    public var listening: Bool { listener != nil }

    public init(snapshot: @escaping () throws -> Transfer, receive: @escaping (Transfer) throws -> Void) {
        self.snapshot = snapshot
        self.receive = receive
    }
    public func stop() {
        session = UUID()
        timeout?.cancel()
        timeout = nil
        channel?.cancel()
        channel = nil
        listener?.cancel()
        listener = nil
    }
    public func serve(_ code: PairCode, loopbackOnly: Bool = false) throws {
        stop()
        let options = code.parameters()
        options.acceptLocalOnly = true
        if loopbackOnly {
            options.requiredLocalEndpoint = .hostPort(host:.ipv4(.loopback),port:.any)
            options.requiredInterfaceType = .loopback
            options.prohibitedInterfaceTypes = nil
        }
        let server = try NWListener(using:options)
        listener = server
        if !loopbackOnly {
            server.service = NWListener.Service(name:code.service,type:PairCode.kind,domain:"local.")
        }
        let epoch = session
        server.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.session == epoch else { return }
                switch state {
                case .ready: self.onListening?()
                case .waiting: self.onResult?(.failure(NearbyError.unreachable))
                case .failed:
                    self.stop()
                    self.onResult?(.failure(NearbyError.unreachable))
                default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.session == epoch, !self.busy else { connection.cancel(); return }
                self.start(connection,asHost:true)
            }
        }
        server.start(queue:.main)
    }
    public func sync(_ code: PairCode, loopbackPort: UInt16? = nil) {
        guard channel == nil, listener == nil else { return }
        let target: NWEndpoint
        let options = code.parameters()
        if let port = loopbackPort, let number = NWEndpoint.Port(rawValue:port) {
            target = .hostPort(host:.ipv4(.loopback),port:number)
            options.prohibitedInterfaceTypes = nil
            options.requiredInterfaceType = .loopback
        } else {
            target = .service(name:code.service,type:PairCode.kind,domain:"local.",interface:nil)
        }
        start(NWConnection(to:target,using:options),asHost:false)
    }
    private func start(_ connection: NWConnection,asHost: Bool) {
        channel = connection
        timeout = Task { [weak self,weak connection] in
            try? await Task.sleep(nanoseconds:15_000_000_000)
            guard !Task.isCancelled,let connection else { return }
            self?.finish(connection,.failure(NearbyError.timeout))
        }
        connection.stateUpdateHandler = { [weak self,weak connection] state in
            Task { @MainActor in
                guard let self,let connection,self.channel === connection else { return }
                switch state {
                case .ready:
                    do {
                        if asHost { try await self.hostRound(connection) }
                        else { try await self.phoneRound(connection) }
                        self.finish(connection,.success(()))
                    } catch { self.finish(connection,.failure(error)) }
                case .waiting(.tls), .failed, .cancelled: self.finish(connection,.failure(NearbyError.unreachable))
                default: break
                }
            }
        }
        connection.start(queue:.main)
    }
    private func finish(_ connection: NWConnection,_ result: Result<Void,Error>) {
        guard connection === channel else { return }
        timeout?.cancel(); timeout = nil
        channel = nil
        connection.cancel()
        onResult?(result)
    }

    private func hostRound(_ c: NWConnection) async throws {
        let data = try snapshot().data()
        // On an unchanged ledger the wire carries only a digest and receipts.
        try await send(Data(SHA256.hash(data:data)),to:c)
        let input = try await read(c)
        if input != Data([0]) {
            try receive(Transfer(data:input))
            try await send(snapshot().data(),to:c)
        } else {
            try await send(Data([0]),to:c)
        }
        guard try await read(c) == Data([1]) else { throw NearbyError.transfer }
    }
    private func phoneRound(_ c: NWConnection) async throws {
        let digest = try await read(c)
        guard digest.count == 32 else { throw NearbyError.transfer }
        let data = try snapshot().data()
        let same = digest == Data(SHA256.hash(data:data))
        try await send(same ? Data([0]) : data,to:c)
        let result = try await read(c)
        if same { guard result == Data([0]) else { throw NearbyError.transfer } }
        else { try receive(Transfer(data:result)) }
        try await send(Data([1]),to:c)
    }
    private func send(_ payload: Data,to c: NWConnection) async throws {
        guard c === channel,!payload.isEmpty,payload.count <= Transfer.maximumBytes else { throw NearbyError.transfer }
        var length = UInt32(payload.count).bigEndian
        let bytes = withUnsafeBytes(of:&length) { Data($0) } + payload
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            c.send(content:bytes,completion:.contentProcessed { error in
                if error != nil { continuation.resume(throwing:NearbyError.transfer) }
                else { continuation.resume() }
            })
        }
        guard c === channel else { throw NearbyError.transfer }
    }
    private func read(_ c: NWConnection) async throws -> Data {
        let head = try await exact(4,from:c)
        let length = head.reduce(0) { ($0 << 8) | Int($1) }
        guard (1...Transfer.maximumBytes).contains(length) else { throw NearbyError.transfer }
        return try await exact(length,from:c)
    }
    private func exact(_ count:Int,from c:NWConnection) async throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            guard c === channel else { throw NearbyError.transfer }
            let n = min(count - bytes.count,65536)
            let next: Data = try await withCheckedThrowingContinuation { continuation in
                c.receive(minimumIncompleteLength:1,maximumLength:n) { data,_,_,error in
                    if error == nil,let data,!data.isEmpty { continuation.resume(returning:data) }
                    else { continuation.resume(throwing:NearbyError.transfer) }
                }
            }
            guard c === channel else { throw NearbyError.transfer }
            bytes.append(next)
        }
        return bytes
    }
}
