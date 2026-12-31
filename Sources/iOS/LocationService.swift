import SwiftUI
import CoreLocation
import UserNotifications
import UIKit

/// No path recording. Only the two place definitions are private to this phone.
/// The only location data crossing devices is "left home/office" or "arrived".
@MainActor
final class LocationService: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = LocationService()
    struct Point: Codable {
        var lat: Double
        var lon: Double
        var coordinate: CLLocationCoordinate2D { .init(latitude:lat,longitude:lon) }
        var location: CLLocation { .init(latitude:lat,longitude:lon) }
    }

    @Published private(set) var spots: [String:Point] = [:]
    @Published private(set) var hasPermission = false
    @Published private(set) var always = false
    @Published private(set) var precise = false
    @Published private(set) var waiting: Place?
    @Published private(set) var running = false
    @Published private(set) var wantsMonitoring = false
    @Published private(set) var report: String?
    @Published private(set) var radius = 180.0
    @Published private(set) var notifications = false
    var supportsRegions:Bool { CLLocationManager.isMonitoringAvailable(for:CLCircularRegion.self) }

    private let manager = CLLocationManager()
    private let defaults = UserDefaults.standard
    private let prefix = "xuyu.region."
    private let placeFile: URL = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("XuyuPrivate",isDirectory:true).appendingPathComponent("places.json")

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        wantsMonitoring = defaults.bool(forKey:"monitorPlaces")
        if defaults.double(forKey:"radius") >= 100 { radius = min(500,defaults.double(forKey:"radius")) }
        if FileManager.default.fileExists(atPath:placeFile.path) {
            do { spots = try JSONDecoder().decode([String:Point].self,from:Data(contentsOf:placeFile)) }
            catch { report = "常用地点读取失败。请解锁 iPhone 后重试。" }
        }
        updateAuthorization()
    }

    func resume() {
        updateAuthorization()
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notifications = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        }
    }

    func requestNotifications() {
        Task {
            do {
                notifications = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
                if !notifications { report = "未开启通知，可以在「核对」查看待确认的路程。" }
            } catch { report = error.localizedDescription }
        }
    }

    func notify(_ hint: Journey) {
        // The first callback can precede the async permission refresh after a cold launch.
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            let allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            notifications = allowed
            guard allowed,TimeStore.shared.ledger.pending.contains(hint) else { return }
            let content = UNMutableNotificationContent()
            content.title = "有一段时间待核对"
            content.body = "约 \(TimeText.length(hint.duration))，打开须臾确认是否为通勤。"
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier:"ride-\(hint.id)",content:content,trigger:nil))
        }
    }

    func setHere(_ place: Place) {
        guard waiting == nil else { return }
        report = nil
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            report = "请在系统设置里允许须臾使用精确位置。"; return
        }
        waiting = place
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { requestFix() }
    }

    private func requestFix() {
        guard manager.accuracyAuthorization == .fullAccuracy else {
            waiting = nil; report = "需要精确位置才能设置常用地点，请在系统设置中开启。"; return
        }
        manager.requestLocation()
    }

    func setRadius(_ value: Double) {
        guard (100...500).contains(value) else { return }
        guard !overlap(spots,value) else { report = "两个范围有重叠，请选小一点的半径。"; return }
        radius = value; defaults.set(value,forKey:"radius")
        report = nil; reconcile(force:true)
    }
    private func overlap(_ locations: [String:Point], _ distance: Double) -> Bool {
        guard let a = locations[Place.home.rawValue], let b = locations[Place.office.rawValue] else { return false }
        return a.location.distance(from:b.location) <= 2 * distance
    }

    func forget(_ place: Place) {
        var current = spots
        current.removeValue(forKey:place.rawValue)
        do {
            try persist(current)
            setMonitoring(false)
            report = "已移除\(place.title)的位置，区域提醒已关闭。"
        } catch { report = error.localizedDescription }
    }

    private func persist(_ value: [String:Point]) throws {
        var directory = placeFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
        try JSONEncoder().encode(value).write(to:placeFile,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        spots = value
    }

    func setMonitoring(_ allow: Bool) {
        report = nil
        if allow && !supportsRegions {
            report = "当前设备不支持区域监测。可以在快捷指令中使用到达、离开触发条件，或手动补记。"
            return
        }
        wantsMonitoring = allow
        defaults.set(allow,forKey:"monitorPlaces")
        if allow && manager.authorizationStatus == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
        reconcile(force:allow)
    }

    private func updateAuthorization() {
        let previous = hasPermission
        always = manager.authorizationStatus == .authorizedAlways
        hasPermission = always || manager.authorizationStatus == .authorizedWhenInUse
        precise = manager.accuracyAuthorization == .fullAccuracy
        if !previous && hasPermission && waiting != nil { requestFix() }
        if !hasPermission && manager.authorizationStatus != .notDetermined { waiting = nil }
        reconcile(force:false)
    }

    private func reconcile(force:Bool) {
        let existing = manager.monitoredRegions.filter { $0.identifier.hasPrefix(prefix) }
        let available = supportsRegions
        let permitted = wantsMonitoring && available && always && precise && spots.count == 2
        if !permitted || force {
            for region in existing { manager.stopMonitoring(for:region) }
            running = false
        }
        guard permitted else {
            if wantsMonitoring && !available { report = "当前设备暂不支持区域监测。" }
            return
        }
        var needsStart = false
        for place in Place.allCases {
            guard let point = spots[place.rawValue] else { continue }
            let identifier = prefix + place.rawValue
            if !force && existing.contains(where:{ $0.identifier == identifier }) { continue }
            let region = CLCircularRegion(center:point.coordinate,radius:min(manager.maximumRegionMonitoringDistance,radius),identifier:identifier)
            region.notifyOnEntry = true; region.notifyOnExit = true
            manager.startMonitoring(for:region)
            needsStart = true
        }
        if !needsStart { running = true }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { updateAuthorization() }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations:[CLLocation]) {
        guard let place = waiting,let location = locations.last else { return }
        waiting = nil
        guard (0...min(100,radius)).contains(location.horizontalAccuracy),abs(location.timestamp.timeIntervalSinceNow) < 120 else {
            report = "这次定位不够准确。请在靠近室外的位置重试。"; return
        }
        var update = spots
        update[place.rawValue] = Point(lat:location.coordinate.latitude,lon:location.coordinate.longitude)
        guard !overlap(update,radius) else { report = "两个地点的范围有重叠，请核对位置或缩小半径。"; return }
        do {
            try persist(update)
            report = "已将当前位置设为\(place.title)。"
            reconcile(force:true)
        } catch { report = error.localizedDescription }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        waiting = nil; report = error.localizedDescription
    }
    func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        running = false; report = "区域监测失败 · " + error.localizedDescription
    }
    func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion) {
        if wantsMonitoring { running = manager.monitoredRegions.filter { $0.identifier.hasPrefix(prefix) }.count == 2 }
    }
    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) { crossed(region,entering:true) }
    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) { crossed(region,entering:false) }
    private func crossed(_ region:CLRegion,entering:Bool) {
        guard wantsMonitoring && always && precise else { return }
        do {
            try Self.receiveRegion(region,entering:entering,at:Date(),store:TimeStore.shared)
            if UIApplication.shared.applicationState == .background { PhoneDelegate.finishExchange() }
        }
        catch { report = error.localizedDescription }
    }
    static func receiveRegion(_ region:CLRegion,entering:Bool,at date:Date,store:TimeStore) throws {
        let prefix = "xuyu.region."
        guard region.identifier.hasPrefix(prefix),let place = Place(rawValue:String(region.identifier.dropFirst(prefix.count))) else { return }
        let boundary:Boundary = place == .home ? (entering ? .enterHome : .leaveHome) : (entering ? .enterOffice : .leaveOffice)
        try store.mark(boundary,at:date)
    }
}

struct LocationPanel: View {
    @ObservedObject private var gps = LocationService.shared
    @Environment(\.openURL) private var openURL
    @State private var capture: Place?
    @State private var expanded = false
    @Environment(\.colorScheme) private var scheme
    private var state: String { gps.running ? "监测中" : (gps.wantsMonitoring ? "待检查" : "未开启") }
    private var detail: String {
        if gps.running { return "到达或离开后，在「核对」确认通勤" }
        if gps.wantsMonitoring { return "请检查位置权限和地点设置" }
        if gps.spots.count == 2 { return "家和公司已设置，按需开启监测" }
        return "设置家和公司，补记通勤"
    }

    var body: some View {
        XuyuCard {
            VStack(alignment: .leading, spacing: 13) {
                DeviceLine(symbol: "location.fill", tint: Activity.commute.color, title: "定位补记",
                           status: state, tone: gps.running ? .ready : (gps.wantsMonitoring ? .warning : .normal),
                           subtitle: detail, key: "location", expanded: $expanded) { EmptyView() }
                if expanded {
                    Divider()
                    preferences
                }
            }
        }
        .confirmationDialog("把此刻所在的位置设为\(capture?.title ?? "")？",isPresented: Binding(
            get:{capture != nil},set:{if !$0 {capture = nil}}),titleVisibility:.visible,presenting:capture) { place in
            Button("确认定位并保存") { gps.setHere(place) }
            Button("取消",role:.cancel) {}
        }
        .onAppear { gps.resume() }
        .onChange(of: gps.report) { _, report in if report != nil { expanded = true } }
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("分别在家和公司时设置当前位置。两地之间漏记的行程会进入「核对」，由你确认。没有位置权限也能手动记录。")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(Place.allCases) { place in
                let set = gps.spots[place.rawValue] != nil
                HStack {
                    Label(place.title, systemImage:place == .home ? "house" : "building.2")
                    Spacer()
                    if gps.waiting == place { ProgressView() }
                    else {
                        if set { Image(systemName:"checkmark.circle.fill").foregroundStyle(Theme.accent) }
                        Button(set ? "重新设置" : "设为当前位置") { capture = place }.buttonStyle(XuyuButton(compact: true))
                            .disabled(gps.waiting != nil)
                        if set {
                            Button { gps.forget(place) } label: { Image(systemName:"minus.circle") }
                                .accessibilityLabel("移除"+place.title)
                        }
                    }
                }.font(.subheadline)
            }
            Picker("地点半径",selection:Binding(get:{gps.radius},set:{gps.setRadius($0)})) {
                ForEach([100,180,300,500],id:\.self) { radius in Text("\(radius) 米").tag(Double(radius)) }
            }
            Toggle("监测到达和离开",isOn:Binding(get:{gps.wantsMonitoring},set:{gps.setMonitoring($0)}))
                .disabled((gps.spots.count != 2 || !gps.supportsRegions) && !gps.wantsMonitoring)
            if !gps.supportsRegions {
                Text("当前设备不支持区域监测。可以使用快捷指令的位置触发条件，或手动补记。")
                    .font(.callout).foregroundStyle(.secondary)
            } else if gps.wantsMonitoring {
                if !gps.always || !gps.precise {
                    Text("后台识别需将位置权限设为「始终」并开启「精确位置」。").foregroundStyle(.orange)
                } else {
                    Label(gps.running ? "两个地点已注册" : "正在注册地点",systemImage:"location.fill").foregroundStyle(Theme.accent)
                }
                if !gps.notifications { Button("允许待核对通知") { gps.requestNotifications() } }
            }
            if let text = gps.report { Text(text).font(.footnote).foregroundStyle(.secondary) }
            if gps.report != nil || gps.wantsMonitoring {
                Button("打开系统设置") { if let url = URL(string:UIApplication.openSettingsURLString) { openURL(url) } }
            }
            Text("仅在此手机保存两个地点的坐标。位置事件可能延迟，经过同一地点又返回时不自动推断通勤。")
                .foregroundStyle(.secondary).font(.caption)
        }
        .tint(XuyuPalette(scheme).accent)
    }
}
