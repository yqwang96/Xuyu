import SwiftUI
import UniformTypeIdentifiers
#if SWIFT_PACKAGE
import TimeCore
#endif

private struct LedgerFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let bytes: Data
    init(_ data: Data) { bytes = data }
    init(configuration:ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw LedgerError.badData }
        bytes = data
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:bytes)
    }
}

struct TransferPanel: View {
    @ObservedObject var store: TimeStore
    @State private var selecting = false
    @State private var exporting = false
    @State private var loading = false
    @State private var document: LedgerFile?
    @State private var candidate: Transfer?
    @State private var count = 0
    @State private var feedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("导入须臾 JSON 账本或手机快捷指令的 Xuyu/inbox.txt。可以用隔空投送在自己的设备间传递。")
                .font(.callout).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { fileActions }
                VStack(alignment: .leading, spacing: 8) { fileActions }
            }.buttonStyle(XuyuButton(compact: true)).disabled(loading || store.localFailure != nil)
            if let feedback { Text(feedback).font(.callout).foregroundStyle(.secondary) }
            Text("仅导入自己的文件。导出文件未加密，含活动、备注、修订和到离事件，不含坐标。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .fileImporter(isPresented:$selecting,allowedContentTypes:[.plainText,.json]) { result in
            switch result {
            case .failure(let error): feedback = error.localizedDescription
            case .success(let url):
                loading = true
                Task {
                    defer { loading = false }
                    do {
                        let incoming = try await Task.detached(priority:.userInitiated) { try Transfer.load(url) }.value
                        count = try store.preview(incoming)
                        if count > 0 { candidate = incoming }
                        else if let check = incoming.check {
                            feedback = "读到联通测试 · \(TimeText.day(check)) \(TimeText.clock(check))。没有新增活动。"
                        } else { feedback = "这些记录已存在，没有重复导入。" }
                    } catch { feedback = error.localizedDescription }
                }
            }
        }
        .confirmationDialog("合并 \(count) 条新记录？",isPresented:Binding(get:{candidate != nil},set:{if !$0 {candidate = nil}}),
                            titleVisibility:.visible,presenting:candidate) { value in
            Button("确认导入") {
                do { feedback = "已合并 \(try store.receive(value,importedFile:true)) 条记录。" }
                catch { feedback = error.localizedDescription }
            }
            Button("取消",role:.cancel) {}
        } message: { _ in
            Text("已有记录会保留。活动、修订与撤销会按原时间重新计算，已连接的设备也会收到更新。")
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,
                      defaultFilename:"须臾账本-" + TimeText.day(store.ledger.now)) { result in
            switch result {
            case .success: feedback = "已导出账本，可隔空投送给自己的另一台设备。"
            case .failure(let error): feedback = error.localizedDescription
            }
            document = nil
        }
    }

    @ViewBuilder private var fileActions: some View {
        Button("导入记录") { selecting = true }
        Button("导出账本") {
            do {
                document = try LedgerFile(store.exportEntries().data())
                exporting = true
            } catch { feedback = error.localizedDescription }
        }
        if loading { ProgressView().controlSize(.small) }
    }
}
