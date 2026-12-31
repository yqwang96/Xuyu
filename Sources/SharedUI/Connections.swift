import SwiftUI
import UniformTypeIdentifiers
#if SWIFT_PACKAGE
import TimeCore
#endif
#if os(macOS)
import AppKit
import ServiceManagement
#endif

struct Connections: View {
    @ObservedObject var store: TimeStore
    var viewportHeight: CGFloat = 650
    @State private var pickFolder = false
    @State private var cloudExpanded = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    #if os(macOS)
    @AppStorage(MenuBarDisplay.key) private var menuDisplay = MenuBarDisplay.selected()
    @State private var autoLaunch = SMAppService.mainApp.status == .enabled
    #endif

    private var colors: XuyuPalette { XuyuPalette(scheme) }
    // Use a tighter rhythm on a small Mac without shrinking controls on a phone.
    private var spacing: CGFloat {
        guard viewportHeight >= 650 else { return max(-1, (viewportHeight - 650) / 130) }
        return min(1, (viewportHeight - 650) / 210)
    }
    private var rowHeight: CGFloat { 46 + spacing * (spacing < 0 ? 7 : 12) }
    private var connectionPadding: CGFloat { 17 + spacing * (spacing < 0 ? 7 : 10) }
    private var version: String {
        if let value = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String { return value }
        #if os(macOS)
        return "1.2.6"
        #else
        return "1.2.5"
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16 + spacing * 5) {
            heading
            if let trouble = store.localFailure {
                Label(trouble, systemImage: "exclamationmark.triangle.fill").font(.callout)
                    .foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            XuyuCard(padding: 0) {
                VStack(spacing: 0) {
                    cloud.padding(.vertical, connectionPadding)
                    Divider()
                    NearbyPanel(bridge: store.nearby, available: store.localFailure == nil).padding(.vertical, connectionPadding)
                    if store.check != nil || store.lastOther != nil || store.enabled {
                        Divider()
                        lastEvent.padding(.vertical, 13 + spacing * 4)
                    }
                }.padding(.horizontal, 18)
            }
            #if os(macOS)
            HStack(alignment: .top, spacing: 16 + spacing * 5) {
                tools
                menuPreferences
            }
            #else
            LocationPanel()
            tools
            #endif
            footer
        }
        .foregroundStyle(colors.title)
        .tint(colors.accent)
        .fileImporter(isPresented: $pickFolder, allowedContentTypes: [.folder]) { result in
            do { store.connect(try result.get()) }
            catch let error as CocoaError where error.code == .userCancelled { return }
            catch { store.message = error.localizedDescription }
        }
    }

    private var heading: some View {
        XuyuBanner(minimumHeight: 106 + spacing * (spacing < 0 ? 24 : 40)) {
            VStack(alignment: .leading, spacing: 10) {
                XuyuPageTitle("设备与同步")
                HStack(spacing: 6) {
                    Image(systemName: store.localFailure == nil ? "checkmark.shield" : "exclamationmark.triangle")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(store.localFailure == nil ? colors.accent : Color.red)
                    #if os(macOS)
                    Text(store.localFailure == nil ? "记录优先保存在这台 Mac" : "本机账本读取异常")
                    #else
                    Text(store.localFailure == nil ? "记录先存入这部 iPhone" : "本机账本读取异常")
                    #endif
                }.font(.subheadline).foregroundStyle(colors.quiet)
            }
        }
    }

    private var cloud: some View {
        let summary = CloudSummary(store)
        return VStack(alignment: .leading, spacing: 14) {
            DeviceLine(symbol: "icloud.fill", tint: Activity.work.color, title: "iCloud 云盘",
                       status: summary.status, tone: summary.tone, subtitle: summary.message,
                       key: "cloud", expanded: $cloudExpanded) {
                if store.enabled {
                    Button { store.refresh(); store.synchronize() } label: {
                        HStack(spacing: 5) {
                            if store.syncing { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.clockwise") }
                            Text(store.syncing ? "读写中" : (store.syncNote == nil ? "刷新" : "重试"))
                        }
                    }
                    .buttonStyle(XuyuButton(compact: true))
                    .help("立即刷新共享文件夹")
                    .accessibilityIdentifier("device.refresh")
                    .disabled(store.syncing || store.localFailure != nil)
                } else {
                    #if os(macOS)
                    Button("连接云盘") { store.setDrive(true) }.buttonStyle(XuyuButton(compact: true))
                        .disabled(store.localFailure != nil).accessibilityIdentifier("device.enableCloud")
                    #else
                    Button("选择 Xuyu 文件夹") { pickFolder = true }.buttonStyle(XuyuButton(compact: true))
                        .disabled(store.localFailure != nil).accessibilityIdentifier("device.pickCloud")
                    #endif
                }
            }
            if cloudExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    if let trouble = store.syncNote {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "info.circle").foregroundStyle(colors.amber)
                            Text(trouble).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("device.cloud.details")
                        }.font(.callout)
                    }
                    if store.enabled {
                        LabeledContent("同步目录", value: store.connectionName.isEmpty ? "待选择" : store.connectionName)
                            .font(.subheadline)
                    }
                    Text("两端选择同一个「iCloud 云盘 → 快捷指令 → Xuyu」文件夹。读写时间只表示本机访问过目录，另一端可能稍后收到记录。暂停同步会保留历史记录。")
                        .font(.subheadline).foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
                    cloudActions
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(colors.inset, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    @ViewBuilder private var cloudActions: some View {
        let layout = size >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) :
                                     AnyLayout(HStackLayout(spacing: 12))
        layout {
            #if os(macOS)
            if store.enabled, let url = store.connectedFolder {
                Button("显示文件夹") { NSWorkspace.shared.open(url) }
                    .buttonStyle(XuyuButton(compact: true))
            }
            #endif
            #if os(macOS)
            chooseFolder
            #else
            if store.enabled { chooseFolder }
            #endif
            if store.enabled {
                if size < .xLarge { Spacer(minLength: 0) }
                Button("暂停同步") { store.setDrive(false) }.buttonStyle(.plain)
                    .foregroundStyle(colors.quiet).accessibilityIdentifier("device.pauseCloud")
            }
        }
    }

    private var chooseFolder: some View {
        Button(store.enabled ? "重新选择文件夹" : "选择 Xuyu 文件夹") { pickFolder = true }
            .buttonStyle(XuyuButton(compact: true)).disabled(store.localFailure != nil)
            .accessibilityIdentifier("device.changeCloud")
    }
    private func stamp(_ time: Date) -> String {
        let cal = store.ledger.calendar
        return "\(cal.component(.month, from: time))月\(cal.component(.day, from: time))日 " + TimeText.clock(time, calendar: cal)
    }
    private var lastEvent: some View {
        let test = store.check.map(stamp) ?? "暂无"
        let last = store.lastOther.map { $0.source.title + " · " + stamp($0.timestamp) } ?? "暂无其他设备记录"
        #if os(macOS)
        let layout = AnyLayout(HStackLayout(spacing: 14))
        #else
        let layout = AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
        #endif
        return layout {
            summary("联通测试", value: test, symbol: "waveform.path.ecg")
            #if os(macOS)
            if viewportHeight > 600 { Divider() } else { Spacer(minLength: 2) }
            #endif
            summary("最近收到", value: last, symbol: "arrow.down.circle")
                .help("按其他设备记录的发生时间显示，含快捷指令和导入的记录。")
        }.font(.caption)
    }
    @ViewBuilder private func summary(_ key: String, value: String, symbol: String) -> some View {
        #if os(macOS)
        if viewportHeight > 600 {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(colors.accent).frame(width: 32, height: 32)
                    .background(colors.accent.opacity(0.075), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(key).foregroundStyle(colors.quiet)
                    Text(value).font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(colors.title)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
        } else {
            inlineSummary(key, value: value, symbol: symbol)
        }
        #else
        inlineSummary(key, value: value, symbol: symbol)
        #endif
    }

    private func inlineSummary(_ key: String, value: String, symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).frame(width: 14).foregroundStyle(colors.quiet)
            Text(key).foregroundStyle(colors.quiet)
            #if os(iOS)
            Spacer(minLength: 4)
            #endif
            Text(value).monospacedDigit().foregroundStyle(colors.title)
        }.accessibilityElement(children: .combine)
    }

    private var tools: some View {
        XuyuCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                #if os(macOS)
                sectionTitle("iPhone 与数据")
                DeviceDisclosure(title: "iPhone 快捷指令", symbol: "square.stack.3d.up", key: "shortcuts", rowHeight: rowHeight) {
                    Text("没有安装 iPhone 原生版时，可以把须臾的快捷指令隔空投送到手机，也可以在两端开启快捷指令的 iCloud 同步。")
                    Text("先运行「须臾·联通测试」，对照上方测试时间。「须臾·切换」可选择活动，「须臾·通勤」可以添加到主屏幕。")
                    if let folder = Bundle.main.url(forResource: "Shortcuts", withExtension: nil) {
                        Button("查看可导入的指令") { NSWorkspace.shared.open(folder) }
                            .buttonStyle(XuyuButton(compact: true))
                    } else {
                        Text("本次构建未附带已签名的快捷指令。可在工程中按使用指南生成，也可以直接使用 iPhone 原生版。")
                            .foregroundStyle(.secondary)
                    }
                }.font(.subheadline)
                Divider()
                DeviceDisclosure(title: "定位补记", symbol: "location", key: "location", rowHeight: rowHeight) {
                    Text("在 iPhone 须臾的「设备」页设置家和公司。漏记的通勤会进入「核对」，确认后才计入统计。")
                    Text("也可在快捷指令的自动化中将四个到达和离开事件关联到同名指令。选择一种方式即可。两端只交换地点事件名称和时间。")
                }.font(.subheadline)
                Divider()
                #else
                sectionTitle("数据与连接")
                DeviceDisclosure(title: "连接到 Mac", symbol: "laptopcomputer", key: "mac") {
                    Text("在 Mac 打开「须臾 → 设备 → 开启并配对」，用这部 iPhone 扫描配对码。回到同一局域网后，打开须臾即可同步。")
                    Text("也可以在两端选中同一个「iCloud 云盘 → 快捷指令 → Xuyu」文件夹。")
                }.font(.subheadline)
                Divider()
                #endif
                DeviceDisclosure(title: "文件传递与备份", symbol: "folder", key: "transfer", rowHeight: rowHeight) {
                    TransferPanel(store: store)
                }
            }.padding(.horizontal, 18).padding(.bottom, 7)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.headline).padding(.top, 17).padding(.bottom, 9).accessibilityAddTraits(.isHeader)
    }

    #if os(macOS)
    private var menuPreferences: some View {
        XuyuCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                sectionTitle("菜单栏")
                HStack {
                    Text("显示内容")
                    Spacer()
                    Picker("菜单栏显示内容", selection: $menuDisplay) {
                        ForEach(MenuBarDisplay.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.menu).labelsHidden().frame(width: 166)
                    .accessibilityIdentifier("device.menuBarDisplay")
                    .onChange(of: menuDisplay) { _, _ in store.onRefresh?() }
                }
                .frame(minHeight: rowHeight)
                Divider()
                HStack {
                    Text("效果预览").foregroundStyle(colors.quiet)
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: Activity.work.symbol)
                        let example = menuDisplay.text(for: .work, duration: "01:36")
                        if !example.isEmpty { Text(example) }
                    }
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(colors.inset, in: Capsule())
                    .accessibilityElement(children: .combine)
                }.frame(minHeight: rowHeight)
                Divider()
                preference("登录 Mac 时打开须臾", value: Binding(get: { autoLaunch }, set: { enable in
                    do {
                        if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                    } catch { store.message = error.localizedDescription }
                    autoLaunch = SMAppService.mainApp.status == .enabled
                }))
            }.padding(.horizontal, 18).padding(.bottom, 7)
        }
    }

    private func preference(_ label: String, value: Binding<Bool>) -> some View {
        HStack {
            Text(label).font(.body)
            Spacer()
            Toggle(label, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(minHeight: rowHeight).accessibilityElement(children: .combine)
    }
    #endif

    private var footer: some View {
        HStack {
            Text("须臾  " + version).foregroundStyle(colors.quiet)
            Spacer()
            #if os(macOS)
            if let url = Bundle.main.url(forResource: "Guide", withExtension: "html") {
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 5) {
                        Text("连接与定位指南")
                        Image(systemName: "arrow.up.right")
                    }
                }.buttonStyle(.plain).foregroundStyle(colors.accent)
            }
            #endif
        }.font(.caption).padding(.horizontal, 5)
    }
}
