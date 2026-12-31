import SwiftUI
import AppIntents
import UserNotifications
import UIKit

@main
struct XuyuPhone: App {
    @UIApplicationDelegateAdaptor(PhoneDelegate.self) var delegate
    @StateObject private var store = TimeStore.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Dashboard(store:store)
                .onOpenURL { url in
                    guard url.scheme == "xuyu", url.host == "switch", let item = Activity(rawValue:url.lastPathComponent) else { return }
                    store.switchTo(item)
                    store.showToday()
                }
                .onAppear { store.start() }
        }
        .onChange(of:phase) { _,value in
            if value == .active {
                LocationService.shared.resume()
                store.refresh(); store.synchronize()
            }
            if value == .background { PhoneDelegate.finishExchange() }
        }
    }
}

@MainActor
final class PhoneDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        let store = TimeStore.shared
        #if DEBUG && targetEnvironment(simulator)
        if let root = Acceptance.simulatorRoot,store.isIsolated {
            store.start()
            Task { await Acceptance.phone(root,store:store) }
            return true
        }
        #endif
        store.onSuggestion = { hint in LocationService.shared.notify(hint) }
        store.start()
        LocationService.shared.resume()
        return true
    }

    static func finishExchange() {
        let app = UIApplication.shared
        let store = TimeStore.shared
        guard store.enabled || store.nearby.active else { return }
        var task = UIBackgroundTaskIdentifier.invalid
        func finish() {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName:"保存须臾记录") { finish() }
        store.synchronize()
        Task { @MainActor in
            for _ in 0..<50 where store.syncing || store.nearby.exchanging { try? await Task.sleep(nanoseconds:200_000_000) }
            finish()
        }
    }

    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter, didReceive response:UNNotificationResponse) async {
        await MainActor.run { TimeStore.shared.showToday(2) }
    }
}

enum ActivityChoice: String, AppEnum {
    case work, commute, life, meal, study, exercise, leisure, sleep, untracked
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "活动"
    static var caseDisplayRepresentations: [Self:DisplayRepresentation] = [
        .work:"工作", .commute:"通勤", .life:"生活", .meal:"用餐", .study:"学习",
        .exercise:"运动", .leisure:"娱乐", .sleep:"睡眠", .untracked:"暂停记录"
    ]
}

struct RecordIntent: AppIntent {
    static var title: LocalizedStringResource = "切换须臾活动"
    static var description = IntentDescription("结束上一段活动并开始新的记录。")
    static var openAppWhenRun: Bool = false
    @Parameter(title:"活动") var activity: ActivityChoice
    static var parameterSummary: some ParameterSummary {
        Summary("切换到 \(\.$activity)")
    }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = TimeStore.shared
        let target = Activity(rawValue:activity.rawValue) ?? .untracked
        try store.record(.change(target,note:""))
        if store.enabled || store.nearby.active {
            for _ in 0..<25 where store.syncing || store.nearby.exchanging { try? await Task.sleep(nanoseconds:100_000_000) }
        }
        return .result(dialog:"已记录\(target.title)")
    }
}

struct XuyuShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent:RecordIntent(),phrases:["用\(.applicationName)记录活动","在\(.applicationName)切换到\(\.$activity)"],
                    shortTitle:"切换活动",systemImageName:"clock.badge.checkmark")
    }
}
