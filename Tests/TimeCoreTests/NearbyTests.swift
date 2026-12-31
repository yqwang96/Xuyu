import Foundation
import Testing
@testable import TimeCore

@MainActor
private final class Endpoint {
    var ledger = Archive()
    var written = 0
    var results = [Bool]()
    var listening = false
    var error: String?
    lazy var link: NearbyLink = {
        let engine = NearbyLink(snapshot:{ [unowned self] in
            Transfer(entries:self.ledger.entries)
        },receive:{ [unowned self] incoming in
            self.written += try self.ledger.merge(incoming.entries)
        })
        engine.onListening = { [weak self] in self?.listening = true }
        engine.onResult = { [weak self] outcome in
            switch outcome {
            case .success: self?.results.append(true)
            case .failure(let error): self?.results.append(false); self?.error = error.localizedDescription
            }
        }
        return engine
    }()
    func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 {
            if condition() { return }
            try await Task.sleep(nanoseconds:25_000_000)
        }
        throw NearbyError.timeout
    }
}

@Test @MainActor func nearbyRoundTripAndNoDuplicates() async throws {
    let mac = Endpoint(), phone = Endpoint()
    let pair = PairCode()
    let restored = try #require(PairCode(text:pair.text))
    #expect(pair == restored)
    #expect(PairCode(text:"XY1.fake.key") == nil)
    let stamp = Date().addingTimeInterval(-6000)
    try mac.ledger.merge([Entry(.change(.work,note:"研发"),at:stamp,source:.mac)],local:true)
    try phone.ledger.merge([Entry(.change(.commute,note:""),at:stamp.addingTimeInterval(2400),source:.phone)],local:true)
    try mac.link.serve(pair,loopbackOnly:true)
    defer { mac.link.stop(); phone.link.stop() }
    try await mac.waitUntil { mac.listening }
    let port = try #require(mac.link.boundPort)
    for n in 1...3 {
        if n == 3 {
            let added = (0..<1000).map { i in
                Entry(.change(i % 2 == 0 ? .life : .meal,note:""),at:stamp.addingTimeInterval(2700 + Double(i)),source:.phone)
            }
            try phone.ledger.merge(added,local:true)
        }
        phone.link.sync(restored,loopbackPort:port)
        try await mac.waitUntil { mac.results.count >= n && phone.results.count >= n }
        #expect(mac.results.last == true && phone.results.last == true)
        #expect(mac.ledger.entries == phone.ledger.entries)
        #expect(phone.written == 1)
        #expect(mac.written == (n == 3 ? 1001 : 1))
    }
}

@Test @MainActor func nearbyRequiresPairedDevice() async throws {
    let mac = Endpoint(), phone = Endpoint(), code = PairCode()
    try mac.ledger.merge([Entry(.change(.work,note:"本机"))])
    try phone.ledger.merge([Entry(.change(.commute,note:"手机"))])
    try mac.link.serve(code,loopbackOnly:true)
    defer { mac.link.stop(); phone.link.stop() }
    try await mac.waitUntil { mac.listening }
    let port = try #require(mac.link.boundPort)
    let other = PairCode()
    let mismatch = try #require(PairCode(text:other.text.replacingOccurrences(of:other.name,with:code.name)))
    phone.link.sync(mismatch,loopbackPort:port)
    try await mac.waitUntil { !phone.results.isEmpty }
    #expect(phone.results == [false])
    #expect(mac.written == 0 && phone.written == 0)
    #expect(phone.ledger.entries.count == 1 && mac.ledger.entries.count == 1)
}
