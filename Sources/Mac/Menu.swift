import AppKit
import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

/// Only the collapsed status item uses this preference. The panel always
/// renders the complete running activity directly from the ledger.
enum MenuBarDisplay: String, CaseIterable {
    case iconAndDuration, iconAndName, full, iconOnly

    static let key = "menuBarDisplay"
    static func selected(in defaults: UserDefaults = .standard) -> Self {
        if let value = defaults.string(forKey: key), let display = Self(rawValue: value) {
            return display
        }
        // Keep explicit choices from the two switches in older Mac versions.
        if defaults.bool(forKey: "compactIcon") { return .iconOnly }
        if defaults.bool(forKey: "smallMenu") { return .iconAndName }
        return .iconAndDuration
    }

    var label: String {
        switch self {
        case .iconAndDuration: "图标和时长"
        case .iconAndName: "图标和名称"
        case .full: "图标、名称和时长"
        case .iconOnly: "仅图标"
        }
    }

    private var showsName: Bool { self == .iconAndName || self == .full }

    func text(for activity: Activity, duration: String, pending: Bool = false) -> String {
        let name = activity == .untracked ? "须臾" : activity.title
        let showsTime = activity != .untracked && (self == .iconAndDuration || self == .full)
        return [showsName ? name : nil, showsTime ? duration : nil, showsName && pending ? "•" : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    @MainActor
    func apply(to button: NSStatusBarButton, current: Running, now: Date, pending: Bool) {
        let active = current.activity != .untracked
        let name = active ? current.activity.title : "须臾"
        let duration = TimeText.stopwatch(current.elapsed(at: now))
        let title = text(for: current.activity, duration: duration, pending: pending)
        let symbol = active ? current.activity.symbol : "clock"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
        image?.isTemplate = true
        button.image = image
        button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        button.title = title.isEmpty ? "" : " " + title
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        let hint = active ? (showsName ? name + " " : "已用 ") + duration : "点击开始记录"
        button.toolTip = "须臾 · " + hint + (pending ? " · 有待核对记录" : "")
    }
}

@MainActor
final class MacController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var item: NSStatusItem?
    private let panel = StatusPanel()
    private var window: NSWindow?
    private var store: TimeStore!
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let index = CommandLine.arguments.firstIndex(of:"--preview"), CommandLine.arguments.indices.contains(index+1) {
            do { try PreviewShots.render(into:URL(fileURLWithPath:CommandLine.arguments[index+1])) }
            catch { print("预览失败",error); exit(1) }
            exit(0)
        }
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "--clock-check"), CommandLine.arguments.indices.contains(index + 1) {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            Task {
                do { try await DesignChecks.clock(output); exit(0) }
                catch { print("时间滚轮验收失败", error); exit(1) }
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--page-actions"), CommandLine.arguments.indices.contains(index + 1) {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            Task {
                do { try await DesignChecks.interactions(output); exit(0) }
                catch { print("页面操作验收失败", error); exit(1) }
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--pages-check"), CommandLine.arguments.indices.contains(index + 1) {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            Task {
                do { try await DesignChecks.pages(output); exit(0) }
                catch { print("主窗口验收失败", error); exit(1) }
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--design-check"), CommandLine.arguments.indices.contains(index + 1) {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            Task {
                do { try await DesignChecks.run(output); exit(0) }
                catch { print("界面验收失败", error); exit(1) }
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of:"--handoff-check"), CommandLine.arguments.indices.contains(index+1) {
            let directory = URL(fileURLWithPath:CommandLine.arguments[index+1],isDirectory:true)
            Task {
                do { try await Acceptance.mac(directory); exit(0) }
                catch { print("Mac 验收失败",error); exit(1) }
            }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of:"--panel-check"), CommandLine.arguments.indices.contains(index+1) {
            let output = URL(fileURLWithPath:CommandLine.arguments[index+1])
            Task {
                do { try await PanelChecks.run(output); exit(0) }
                catch { print("菜单验收失败", error); exit(1) }
            }
            return
        }
        #endif
        let testing = CommandLine.arguments.contains("--isolated")
        if !testing, let id = Bundle.main.bundleIdentifier,
           let existing = NSRunningApplication.runningApplications(withBundleIdentifier:id).first(where:{ $0 != .current }) {
            existing.activate(options:[])
            NSApp.terminate(nil)
            return
        }
        store = testing ? TimeStore(isolatedDirectory:FileManager.default.temporaryDirectory.appendingPathComponent("xuyu-" + UUID().uuidString)) : .shared
        makeMenu()
        let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        item = status
        status.button?.target = self
        status.button?.action = #selector(toggle(_:))
        status.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        NotificationCenter.default.addObserver(self,selector:#selector(screenChanged),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        store.onRefresh = { [weak self] in self?.updateLabel() }
        store.start()
        timer = Timer.scheduledTimer(withTimeInterval:5,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.updateLabel() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(wake),
                                                         name:NSWorkspace.didWakeNotification,object:nil)
        let analytics = CommandLine.arguments.contains("--analytics")
        let devices = CommandLine.arguments.contains("--devices")
        if testing || analytics || devices || CommandLine.arguments.contains("--dashboard") || !UserDefaults.standard.bool(forKey:"shownFirst") {
            open(devices ? 3 : (analytics ? 1 : 0))
            if !testing { UserDefaults.standard.set(true,forKey:"shownFirst") }
        }
    }

    private func makeMenu() {
        let bar = NSMenu()
        let app = NSMenuItem()
        bar.addItem(app); app.submenu = NSMenu()
        app.submenu?.addItem(withTitle:"统计分析",action:#selector(analytics),keyEquivalent:"2").target = self
        app.submenu?.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.submenu?.addItem(withTitle:"退出须臾",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenuItem()
        bar.addItem(edit); edit.submenu = NSMenu(title:"编辑")
        for (name,selector,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("拷贝","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.submenu?.addItem(withTitle:name,action:Selector(selector),keyEquivalent:key)
        }
        NSApp.mainMenu = bar
    }

    @objc private func analytics() { open(1) }
    @objc private func wake() { store.refresh(); store.synchronize() }
    @objc private func screenChanged() { if panel.isVisible { panel.hideMenu() } }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool) -> Bool {
        if store != nil { open(0) }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    private func updateLabel() {
        guard let button = item?.button else { return }
        MenuBarDisplay.selected().apply(to: button, current: store.ledger.current, now: Date(),
                                        pending: store.ledger.reviewCount > 0)
    }

    @objc private func toggle(_ sender:Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp { open(0); return }
        if panel.isVisible { panel.hideMenu(); return }
        store.refresh(); store.synchronize()
        guard let button = item?.button else { return }
        panel.present(menu:menuView,button:button)
    }

    private var menuView: StatusMenu {
        StatusMenu(store:store, dashboard:{ [weak self] page in self?.open(page) },
            edit:{ [weak self] request in
                self?.open(0)
                DispatchQueue.main.async { self?.store.editor = request }
            },close:{NSApp.terminate(nil)})
    }

    private func open(_ page:Int) {
        panel.hideMenu()
        store.refresh(); store.showToday(page); store.synchronize()
        if window == nil {
            let content = NSHostingController(rootView:Dashboard(store:store))
            let w = NSWindow(contentViewController:content)
            w.title = "须臾" + (store.isIsolated ? " · 测试" : "")
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask = [.titled,.closable,.miniaturizable,.resizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width:744,height:707))
            w.minSize = NSSize(width:645,height:565)
            w.center()
            w.setFrameAutosaveName(store.isIsolated ? "Xuyu Test" : "Xuyu Dashboard")
            window = w
        }
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
    }
}
