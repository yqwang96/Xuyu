import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif
#if os(macOS)
import CoreImage
import CoreImage.CIFilterBuiltins
#else
import VisionKit
import AVFoundation
#endif

struct NearbyPanel: View {
    @ObservedObject var bridge: NearbyBridge
    @State private var endPairing = false
    #if os(macOS)
    @State private var show = false
    @State private var manual = false
    private func qr(_ code:PairCode) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.text.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage?.transformed(by:CGAffineTransform(scaleX:8,y:8)) else { return nil }
        return CIContext().createCGImage(image,from:image.extent)
    }
    #else
    @State private var scanning = false
    @State private var manual = false
    @State private var value = ""
    @State private var problem: String?
    @State private var proposed: PairCode?
    private func prepare(_ text: String) {
        scanning = false
        guard let pair = PairCode(text:text) else {
            problem = NearbyError.invalidCode.localizedDescription
            return
        }
        problem = nil; value = ""; proposed = pair
    }
    private func scan() {
        guard DataScannerViewController.isSupported else {
            manual = true; problem = "此手机不支持扫码，请粘贴 Mac 显示的配对码。"
            return
        }
        Task {
            let allowed = await AVCaptureDevice.requestAccess(for:.video)
            guard allowed,DataScannerViewController.isAvailable else {
                manual = true; problem = "相机当前不可用，可以粘贴配对码。"
                return
            }
            problem = nil; scanning = true
        }
    }
    #endif

    var available = true
    @Environment(\.colorScheme) private var scheme
    @State private var expanded = false
    private var colors: XuyuPalette { XuyuPalette(scheme) }

    private var status: String {
        if bridge.notice != nil { return "待检查" }
        if bridge.exchanging { return "交换中" }
        if bridge.last != nil { return "已配对" }
        #if os(macOS)
        if bridge.accepting { return "等待连接" }
        #else
        if bridge.code != nil { return "已配对" }
        #endif
        return bridge.active ? "准备中" : "未开启"
    }
    private var subtitle: String {
        if bridge.notice != nil { return "展开查看附近同步详情" }
        if let last = bridge.last { return "最近成功 " + TimeText.day(last) + " " + TimeText.clock(last) }
        return "同一局域网内同步，无需云盘"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceLine(symbol: "laptopcomputer.and.iphone", tint: colors.accent, title: "附近同步",
                       status: status,
                       tone: bridge.notice != nil ? .warning : (bridge.last != nil ? .ready : .normal),
                       subtitle: subtitle, key: "nearby", expanded: $expanded) {
                controls.disabled(!available)
            }
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Mac 和 iPhone 都要安装须臾并允许本地网络访问。配对后，在手机上打开须臾就会尝试同步。")
                        .font(.subheadline).foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
                    if let note = bridge.notice {
                        Text(note).font(.callout).foregroundStyle(colors.amber).textSelection(.enabled)
                    }
                    if let code = bridge.code {
                        Text("配对编号  " + code.name).font(.subheadline.monospacedDigit())
                    }
                    #if os(macOS)
                    if show, let code = bridge.code {
                        pairing(code)
                    }
                    #else
                    phonePairing
                    #endif
                    if bridge.active {
                        Button("关闭并解除配对", role: .destructive) { endPairing = true }
                            .font(.subheadline).buttonStyle(.plain).foregroundStyle(colors.quiet)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(colors.inset, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .onChange(of: expanded) { _, visible in
            if !visible {
                manual = false
                #if os(macOS)
                show = false
                #else
                proposed = nil
                value = ""
                problem = nil
                #endif
            }
        }
        .confirmationDialog("关闭附近同步并移除本机配对码？已保存的记录会保留。",isPresented:$endPairing,titleVisibility:.visible) {
            Button("解除配对",role:.destructive) { bridge.disable() }
            Button("取消",role:.cancel) {}
        }
        #if os(macOS)
        .onDisappear { show = false; manual = false }
        .onChange(of:bridge.last) { _,time in if time != nil { show = false; manual = false } }
        #else
        .sheet(isPresented:$scanning) {
            NavigationStack {
                CodeScanner { text in prepare(text) } failed: {
                    scanning = false; manual = true; problem = "未能启动相机，请粘贴配对码。"
                }
                .navigationTitle("扫描自己的 Mac 配对码").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { scanning = false } } }
            }
        }
        .onDisappear { value = ""; proposed = nil }
        #endif
    }

    @ViewBuilder private var controls: some View {
        #if os(macOS)
        if bridge.code != nil {
            Button(show ? "隐藏配对码" : "显示配对码") {
                show.toggle()
                expanded = true
                manual = false
            }.buttonStyle(XuyuButton(compact: true))
        } else {
            Button {
                expanded = true
                bridge.enable(PairCode())
                show = bridge.code != nil
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "qrcode")
                    Text("开启并配对")
                }
            }.buttonStyle(XuyuButton(primary: true, compact: true))
                .accessibilityIdentifier("device.nearby.enable")
        }
        #else
        if bridge.code != nil {
            Button {
                bridge.poll()
            } label: {
                HStack(spacing: 6) {
                    if bridge.exchanging { ProgressView().controlSize(.small) }
                    Text(bridge.exchanging ? "同步中" : "现在同步")
                }
            }.buttonStyle(XuyuButton(primary: true, compact: true)).disabled(bridge.exchanging)
        } else if proposed == nil {
            Button { expanded = true; scan() } label: {
                Label("扫描 Mac 配对码", systemImage: "qrcode.viewfinder")
            }.buttonStyle(XuyuButton(primary: true, compact: true)).accessibilityIdentifier("device.scan")
        }
        #endif
    }

    #if os(macOS)
    private func pairing(_ code: PairCode) -> some View {
        HStack(alignment: .center, spacing: 20) {
            if let image = qr(code) {
                Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 174, height: 174).padding(20)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("须臾配对二维码")
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("用 iPhone 扫码").font(.headline)
                Text("打开「须臾 → 设备 → 扫描 Mac 配对码」，核对上面的配对编号。")
                Text("仅限自己的设备。持有码的设备可以读取并合并所有记录，请勿转发或分享截图。")
                    .foregroundStyle(colors.quiet)
                Button(manual ? "收起文字" : "显示可复制的配对码") { manual.toggle() }
                    .buttonStyle(.plain).foregroundStyle(colors.accent)
                if manual {
                    Text(code.text).font(.caption.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
    #else
    @ViewBuilder private var phonePairing: some View {
        if let problem { Text(problem).foregroundStyle(colors.amber).font(.callout) }
        if let new = proposed {
            Text("请核对 Mac 上的编号 \(new.name)。配对后，两台设备会合并彼此的完整时间账本。")
            HStack {
                Button("确认配对") {
                    bridge.enable(new)
                    proposed = nil
                    manual = false
                }.buttonStyle(XuyuButton(primary: true, compact: true)).disabled(!available)
                Button("取消") { proposed = nil }.buttonStyle(XuyuButton(compact: true))
            }
        } else if bridge.code == nil {
            Button(manual ? "收起" : "粘贴配对码") { manual.toggle() }
                .buttonStyle(.plain).foregroundStyle(colors.accent).accessibilityIdentifier("device.manual")
            if manual {
                SecureField("来自自己 Mac 的配对码", text: $value)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                Button("核对设备") { prepare(value) }.buttonStyle(XuyuButton(compact: true))
                    .disabled(value.isEmpty || !available)
            }
        }
    }
    #endif
}

#if os(iOS)
private struct CodeScanner: UIViewControllerRepresentable {
    let found:(String)->Void
    let failed:()->Void
    @MainActor final class Coordinator: NSObject,DataScannerViewControllerDelegate {
        let parent: CodeScanner
        var consumed = false
        init(_ parent:CodeScanner) { self.parent = parent }
        func dataScanner(_ scanner:DataScannerViewController,didAdd added:[RecognizedItem],allItems:[RecognizedItem]) {
            guard !consumed else { return }
            for item in added {
                if case .barcode(let code) = item,let text = code.payloadStringValue,text.hasPrefix("XY1.") {
                    consumed = true; scanner.stopScanning(); parent.found(text); return
                }
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context:Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],
            qualityLevel:.balanced,recognizesMultipleItems:false,isHighlightingEnabled:true)
        scanner.delegate = context.coordinator
        DispatchQueue.main.async {
            do { try scanner.startScanning() }
            catch { failed() }
        }
        return scanner
    }
    func updateUIViewController(_ controller:DataScannerViewController,context:Context) {}
    static func dismantleUIViewController(_ scanner:DataScannerViewController,coordinator:Coordinator) {
        scanner.stopScanning()
    }
}
#endif
