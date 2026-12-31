#if DEBUG && (os(macOS) || targetEnvironment(simulator))
import Foundation
#if SWIFT_PACKAGE
import TimeCore
#endif
#if os(iOS)
import CoreLocation
#endif

/// Cross-runtime acceptance run in a disposable simulator Documents directory.
/// The only shared files used before the drive test are a temporary pairing
/// fixture, progress markers and test results. Time records go over TLS first.
@MainActor enum Acceptance {
    static func wait(_ description:String,_ condition:() throws -> Bool) async throws {
        for _ in 0..<400 {
            if try condition() { return }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        throw Failure(description)
    }
    struct Failure: Error,CustomStringConvertible {
        let description:String
        init(_ message:String) { description = message }
    }
    static func check(_ okay:Bool,_ message:String) throws {
        guard okay else { throw Failure(message) }
    }
    /// A run can straddle midnight, Monday, or New Year. Sum disjoint
    /// periods instead of assuming the whole trip falls on today's date.
    static func checkAnalysis(_ ledger: Ledger, commute seconds: TimeInterval) throws {
        guard let from = ledger.entries.first?.timestamp else { throw Failure("missing analytics entries") }
        for period in ReportPeriod.allCases {
            var cursor = from
            var total: TimeInterval = 0
            repeat {
                let report = TimeAnalysis(ledger, period: period, at: cursor)
                total += report.totals[.commute]
                let bars = report.buckets.reduce(0.0) { $0 + $1.totals[.commute] }
                try check(abs(report.totals[.commute] - bars) < 0.01, "commute bars \(period)")
                cursor = report.range.end
            } while cursor < ledger.now
            try check(abs(total - seconds) < 0.01, "commute total \(period)")
        }
    }
    static func write(_ string:String,_ name:String,in root:URL) throws {
        try string.write(to:root.appendingPathComponent(name),atomically:true,encoding:.utf8)
    }
    static func sharedDrive(_ store:TimeStore,_ root:URL) async throws {
        let folder = root.appendingPathComponent("Xuyu",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        store.connect(folder)
        try await wait("connect") { !store.syncing }
        try check(store.enabled && store.lastExchange != nil,store.syncNote ?? store.message ?? "drive folder")
    }
    static func fetch(_ store:TimeStore,until expected:Activity) async throws {
        for _ in 0..<65 {
            if store.ledger.current.activity == expected { return }
            if !store.syncing { store.synchronize() }
            try await Task.sleep(nanoseconds:180_000_000)
        }
        throw Failure(store.syncNote ?? "waiting for " + expected.title)
    }
    // Write only one side's events before reconnecting. The relative clock
    // comes from the first common event, not the host's wall clock or zone.
    struct OfflineDay {
        let base: Date
        @MainActor init(_ store: TimeStore) throws {
            guard let first = store.ledger.entries.first else { throw Failure("missing shared anchor") }
            base = first.timestamp.startOfMinute.addingTimeInterval(-48 * 3600)
        }
        func at(_ h: Int, _ m: Int = 0) -> Date { base.addingTimeInterval(Double(h * 3600 + m * 60)) }

        @MainActor func recordLocalHalf(_ store: TimeStore) throws {
            try check(store.isIsolated && !store.enabled && !store.nearby.active, "unexpected live transport")
            #if os(macOS)
            try store.record(.change(.work, note: ""), at: at(9))
            try store.record(.change(.study, note: ""), at: at(12))
            try store.record(.change(.untracked, note: ""), at: at(12, 30))
            try store.record(.edit([Span(.work, from: at(14), to: at(17))], suggestion: nil), at: at(18, 30))
            try check(store.ledger.intervals(from: at(9), to: at(12)) == [Span(.work, from: at(9), to: at(12))], "Mac isolation")
            #else
            try store.record(.change(.commute, note: ""), at: at(10, 30))
            try store.record(.change(.life, note: ""), at: at(11))
            try store.record(.edit([Span(.commute, from: at(15), to: at(15, 30))], suggestion: nil), at: at(16))
            try check(store.ledger.intervals(from: at(11), to: at(14)) == [Span(.life, from: at(11), to: at(14))], "iPhone isolation")
            #endif
        }

        @MainActor func verify(_ store: TimeStore) throws {
            let parts = store.ledger.intervals(from: at(9), to: at(17))
            try check(parts == [
                Span(.work, from: at(9), to: at(10, 30)), Span(.commute, from: at(10, 30), to: at(11)),
                Span(.life, from: at(11), to: at(12)), Span(.study, from: at(12), to: at(12, 30)),
                Span(.untracked, from: at(12, 30), to: at(14)), Span(.work, from: at(14), to: at(15)),
                Span(.commute, from: at(15), to: at(15, 30)), Span(.untracked, from: at(15, 30), to: at(17))
            ], "offline handoff or overlapping revision")
            try check(parts.reduce(0) { $0 + ($1.activity == .untracked ? 0 : $1.duration) } == 5 * 3600,
                      "lost or duplicated offline duration")
            try check(store.ledger.handoffs.contains { $0.time == at(15) && $0.originalEnd == at(17) },
                      "missing explanation of shortened work interval")
        }
    }
    #if os(macOS)
    static func mac(_ root: URL) async throws {
        guard UUID(uuidString:root.lastPathComponent) != nil,
              root.deletingLastPathComponent().lastPathComponent == "XuyuAcceptance" else { throw Failure("root") }
        let store = TimeStore(isolatedDirectory:root.appendingPathComponent("MacJournal"))
        store.start()
        try check(store.isIsolated && !store.enabled && store.ledger.entries.isEmpty,"isolated Mac")
        try store.record(.change(.work,note:"研发"),at:Date().addingTimeInterval(-3*3600))
        let pair = PairCode()
        try store.nearby.test(pair)
        try await wait("listener") { store.nearby.testPort != nil }
        let fixture = "\(store.nearby.testPort!)\n\(pair.text)"
        try write(fixture,"link",in:root)
        let fm = FileManager.default
        defer { try? fm.removeItem(at:root.appendingPathComponent("link")) }
        print("Mac: local-only listener ready. Test journal has one work tap.")
        try await wait("return from phone") {
            if let issue = store.nearby.notice { throw Failure(issue) }
            return store.ledger.current.activity == .life && store.nearby.last != nil
        }
        let events = store.ledger.entries
        let spans = store.ledger.intervals(from:events[0].timestamp,to:store.ledger.now)
        let commute = spans.filter { $0.activity == .commute }.reduce(0) { $0 + $1.duration }
        let errands = spans.filter { $0.note == "中途办事" }.reduce(0) { $0 + $1.duration }
        try check(store.ledger.shortActivityMerges.contains { $0.activity == .meal && $0.into == .work && $0.duration == 180 },
                  "phone backfill must merge into work on Mac")
        try check(abs(commute-2100) < 0.01 && abs(errands-600) < 0.01 && store.ledger.pending.isEmpty,"duration")
        try checkAnalysis(store.ledger, commute: 2100)
        print("Mac: commute in all four dashboard periods and their bars totals 35 min.")
        let payload = String(decoding:try store.exportEntries().data(),as:UTF8.self)
        try check(!payload.contains(pair.text) && !payload.contains("latitude") && !payload.contains("coordinate"),"private metadata")
        print("Mac: received reviewed commute. 35 min commute + 10 min errands. State life.")
        try store.record(.change(.study,note:"读论文"))
        try write("ready","study",in:root)
        try await wait("cross-device undo") { store.ledger.current.activity == .life }
        let day = try OfflineDay(store)
        try day.recordLocalHalf(store)
        try write("ready", "mac-offline", in: root)
        try await wait("iPhone back online") { fm.fileExists(atPath: root.appendingPathComponent("phone-checked").path) }
        try day.verify(store)
        print("Mac: offline Mac to phone, phone to Mac and earlier-saved commute. 5 hours recorded, 3 hours blank.")
        try await sharedDrive(store,root)
        try write("ready","drive",in:root)
        try await fetch(store,until:.exercise)
        try store.record(.change(.sleep,note:"夜间"))
        try await wait("Mac sleep published") { !store.syncing }
        try check(store.syncNote == nil,store.syncNote ?? "mac error")
        try await wait("phone final") { fm.fileExists(atPath:root.appendingPathComponent("passed").path) }
        let phone = try Transfer.load(root.appendingPathComponent("phone-final.json"))
        let here = try store.exportEntries()
        try check(here.entries == phone.entries,"final histories differ")
        try day.verify(store)
        try check(store.ledger.shortActivityMerges.contains { $0.activity == .exercise && $0.into == .life },
                  "quick phone intent must fold into life on Mac")
        print("Mac: 3 min phone backfill and brief AppIntent run merged. Raw events preserved.")
        print("Mac: both histories match with \(here.entries.count) unique entries. PASS")
    }
    #else
    static var simulatorRoot: URL? {
        guard let run = ProcessInfo.processInfo.environment["XUYU_QA_RUN"],UUID(uuidString:run) != nil else { return nil }
        return FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("XuyuAcceptance").appendingPathComponent(run)
    }

    static func phone(_ root:URL,store:TimeStore) async {
        if Bundle.main.bundleIdentifier == "com.bephdwyq.Xuyu.locationtests" {
            await location(root,store:store)
            return
        }
        var log = ""
        func report(_ line:String) {
            log += line + "\n"
            try? write(log,"phone.log",in:root)
        }
        do {
            try check(store.isIsolated && store.ledger.entries.isEmpty && !store.enabled,"nonempty simulator journal")
            let fixture = try String(contentsOf:root.appendingPathComponent("link"),encoding:.utf8).components(separatedBy:"\n")
            guard fixture.count == 2,let port = UInt16(fixture[0]),let code = PairCode(text:fixture[1]) else { throw Failure("fixture") }
            try? FileManager.default.removeItem(at:root.appendingPathComponent("link"))
            func sync() async throws {
                let prior = store.nearby.last
                try store.nearby.test(code,port:port)
                try await wait("phone exchange") {
                    if let issue = store.nearby.notice { throw Failure(issue) }
                    return store.nearby.last != prior
                }
            }
            func marker(_ name:String) async throws {
                try await wait(name) { FileManager.default.fileExists(atPath:root.appendingPathComponent(name).path) }
            }
            try await sync()
            try check(store.ledger.current.activity == .work && store.ledger.current.note == "研发","Mac to phone")
            report("iOS: received Mac work entry over paired TLS.")
            let arrival = Date().addingTimeInterval(-20*60).startOfMinute
            let depart = arrival.addingTimeInterval(-45*60)
            try store.assign(Span(.meal, from: depart.addingTimeInterval(-1800), to: depart.addingTimeInterval(-1620)), over: nil)
            try check(store.ledger.shortActivityMerges.contains { $0.activity == .meal && $0.into == .work && $0.duration == 180 },
                      "3 min phone backfill")
            report("iOS: 3 min manual backfill merged into prior Mac work.")
            func region(_ place: Place,_ distance:Double) -> CLCircularRegion {
                CLCircularRegion(center:.init(latitude:37.331,longitude: -122.03 + distance),radius:180,
                                 identifier:"xuyu.region."+place.rawValue)
            }
            try LocationService.receiveRegion(region(.office,0),entering:false,at:depart,store:store)
            try LocationService.receiveRegion(region(.office,0),entering:false,at:depart.addingTimeInterval(30),store:store)
            try LocationService.receiveRegion(region(.home,0.1),entering:true,at:arrival,store:store)
            guard let hint = store.ledger.pending.first else { throw Failure("no suggestion") }
            try check(store.ledger.current.activity == .work && hint.duration == 2700 && hint.afterArrival == .life,"pending hint")
            try checkAnalysis(store.ledger, commute: 0)
            store.showToday(2)
            report("iOS: simulated Core Location regions generated one 45 min suggestion; unconfirmed work intact.")
            try write("ready","hint",in:root)
            try await marker("continue")
            let stop = DateInterval(start:depart.addingTimeInterval(900),duration:600)
            try store.accept(hint,start:depart,end:arrival,stop:stop,note:"下班",after:hint.afterArrival)
            try checkAnalysis(store.ledger, commute: 2100)
            report("iOS: all four dashboard commute totals changed from zero to 35 min after review.")
            try await sync()
            try await marker("study")
            try await sync()
            try check(store.ledger.current.activity == .study,"Mac to iOS")
            store.undo()
            try check(store.ledger.current.activity == .life,"undo")
            try await sync()
            report("iOS: confirmed with stop, received Mac study and sent undo.")
            let day = try OfflineDay(store)
            try day.recordLocalHalf(store)
            try await marker("mac-offline")
            try await sync()
            try day.verify(store)
            report("iOS: offline starts agree. Work stopped at 10:30, life at 12:00, edited work at 15:00.")
            try write("ok", "phone-checked", in: root)
            try await marker("drive")
            try await sharedDrive(store,root)
            let intent = RecordIntent()
            intent.activity = .exercise
            _ = try await intent.perform()
            try check(store.ledger.current.activity == .exercise,"AppIntent")
            try await fetch(store,until:.sleep)
            try check(store.ledger.current.note == "夜间","Mac sleep")
            try day.verify(store)
            try check(store.ledger.shortActivityMerges.contains { $0.activity == .exercise && $0.into == .life },
                      "quick phone intent must fold into life on iPhone")
            report("iOS: brief AppIntent run folded into previous life after Mac switch.")
            try store.exportEntries().data().write(to:root.appendingPathComponent("phone-final.json"),options:.atomic)
            report("iOS: recorded exercise through AppIntent, received Mac sleep via shared local folder. PASS")
            store.showToday()
            try write("ok","passed",in:root)
        } catch {
            report("iOS FAIL: \(error)")
            try? write("fail","failed",in:root)
        }
    }
    static func location(_ root:URL,store:TimeStore) async {
        let gps = LocationService.shared
        let fm = FileManager.default
        var log = ""
        func report(_ message:String) {
            log += TimeText.clock(.now) + " " + message + "\n"
            try? write(log,"location.log",in:root)
        }
        func fix(_ place:Place) async throws {
            for _ in 0..<4 {
                gps.setHere(place)
                try await wait("location request") { gps.waiting == nil }
                if gps.spots[place.rawValue] != nil { return }
                report("Retry: " + (gps.report ?? "-"))
                try await Task.sleep(nanoseconds:1_000_000_000)
            }
            throw Failure("location sample")
        }
        do {
            try check(store.isIsolated && !store.enabled && !store.nearby.active,"wrong sandbox")
            gps.resume()
            report("Test-only authorization: always=\(gps.always) precise=\(gps.precise)")
            try await wait("simulated location permission") { gps.always && gps.precise }
            try await fix(.home)
            report("Home set from command-line simulator GPS.")
            gps.setHere(.office)
            try await wait("overlap") { gps.waiting == nil }
            try check(gps.spots.count == 1 && gps.report?.contains("重叠") == true,"overlap check")
            report("Overlapping place rejected.")
            try write("ok","home",in:root)
            try await wait("test office") { fm.fileExists(atPath:root.appendingPathComponent("office").path) }
            try await fix(.office)
            try check(gps.spots.count == 2,"locations")
            let folder = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("XuyuPrivate")
            try check(try folder.resourceValues(forKeys:[.isExcludedFromBackupKey]).isExcludedFromBackup == true,"backup exclusion")
            report("Office saved, coordinate folder excluded from backup.")
            try store.record(.change(.work,note:"测试"),at:Date().addingTimeInterval(-3600))
            var probe: SimulatorRegionProbe?
            defer { probe?.stop() }
            if gps.supportsRegions {
                gps.setMonitoring(true)
                try await wait("region registration") {
                    if gps.report?.contains("失败") == true { throw Failure(gps.report!) }
                    return gps.running
                }
                report("Two monitored regions registered with Core Location.")
            } else {
                report("System monitoring unsupported. Testing a foreground Core Location stream and CLCircularRegion.contains in the simulator only.")
                probe = SimulatorRegionProbe(gps: gps,store:store)
                probe?.start()
                try await wait("first office location") { probe?.atOffice == true }
            }
            try write("ok","monitored",in:root)
            var observed = [String]()
            for _ in 0..<315 {
                let edges = store.ledger.entries.compactMap { e -> String? in
                    if case .boundary(let kind) = e.action { return kind.rawValue }; return nil
                }
                if observed != edges { report("Detected edges: " + edges.joined(separator:",")); observed = edges }
                if let hint = store.ledger.pending.first {
                    try check(hint.from == .office && hint.afterArrival == .life && store.ledger.current.activity == .work,"review")
                    report("Suggestion ready, user confirmation pending. Duration \(Int(hint.duration)) s.")
                    store.showToday(2)
                    gps.setMonitoring(false)
                    try check(!gps.running && !gps.wantsMonitoring,"stop")
                    report(probe == nil ? "System monitoring test PASS" : "Foreground route replay PASS. Background monitoring requires hardware.")
                    try write("ok","passed",in:root)
                    return
                }
                try await Task.sleep(nanoseconds:1_000_000_000)
            }
            throw Failure("simulator did not deliver enough region transitions")
        } catch {
            gps.setMonitoring(false)
            report("Location test FAIL: \(error)")
            try? write("fail","failed",in:root)
        }
    }
    /// Simulation driver only. Never compiled for iPhone hardware. This uses
    /// the simulator's live coordinate stream when its OS has no region support.
    @MainActor final class SimulatorRegionProbe: NSObject,@preconcurrency CLLocationManagerDelegate {
        let manager = CLLocationManager()
        let store:TimeStore
        let regions:[CLCircularRegion]
        var previous = [String:Bool]()
        var atOffice:Bool { previous["xuyu.region.office"] == true }
        init(gps:LocationService,store:TimeStore) {
            self.store = store
            self.regions = Place.allCases.compactMap { spot in
                guard let point = gps.spots[spot.rawValue] else { return nil }
                return CLCircularRegion(center:point.coordinate,radius:gps.radius,identifier:"xuyu.region."+spot.rawValue)
            }
            super.init()
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.delegate = self
        }
        func start() { manager.startUpdatingLocation() }
        func stop() { manager.stopUpdatingLocation() }
        func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
            guard let last = locations.last,last.horizontalAccuracy >= 0 else { return }
            for region in regions {
                let inside = region.contains(last.coordinate)
                let prior = previous.updateValue(inside,forKey:region.identifier)
                if let prior,prior != inside {
                    try? LocationService.receiveRegion(region,entering:inside,at:last.timestamp,store:store)
                }
            }
        }
    }
    #endif
}
#endif
