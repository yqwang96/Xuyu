import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

enum LinkTone { case normal, ready, warning, problem }

struct DeviceLine<Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let status: String
    let tone: LinkTone
    let subtitle: String
    let key: String
    @Binding var expanded: Bool
    @ViewBuilder let actions: () -> Actions
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size

    private var palette: XuyuPalette { XuyuPalette(scheme) }
    private var statusColor: Color {
        switch tone {
        case .warning: palette.amber
        case .ready: palette.accent
        case .normal: palette.quiet
        case .problem: .red
        }
    }

    var body: some View {
        #if os(macOS)
        HStack(spacing: 14) {
            disclosure
            actions()
            arrow
        }.frame(minHeight: 50)
        #else
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                disclosure
                arrow
            }
            actions().padding(.leading, size >= .xxLarge ? 0 : 51)
        }
        #endif
    }

    private var disclosure: some View {
        Button { expanded.toggle() } label: {
            HStack(spacing: 12) {
                if size < .xxLarge {
                    Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                        .foregroundStyle(tint).frame(width: 39, height: 39)
                        .background(tint.opacity(scheme == .dark ? 0.18 : 0.11), in: RoundedRectangle(cornerRadius: 13))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    let layout = size >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 9))
                    layout {
                        Text(title).font(.headline)
                        HStack(spacing: 5) {
                            Circle().fill(statusColor).frame(width: 5, height: 5)
                            Text(status).font(.caption.weight(.medium))
                        }
                        .foregroundStyle(statusColor)
                        .padding(.vertical, 3).padding(.horizontal, 7)
                        .background(statusColor.opacity(scheme == .dark ? 0.14 : 0.085), in: Capsule())
                    }
                    Text(subtitle).font(.subheadline).foregroundStyle(palette.quiet)
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityHint(expanded ? "收起详情" : "展开详情")
            .accessibilityIdentifier("device." + key)
    }
    private var arrow: some View {
        Button { expanded.toggle() } label: {
            #if os(macOS)
            DeviceChevron(open: expanded).frame(width: 26, height: 32).contentShape(Rectangle())
            #else
            DeviceChevron(open: expanded).frame(width: 30, height: 44).contentShape(Rectangle())
            #endif
        }.buttonStyle(.plain).accessibilityLabel((expanded ? "收起" : "展开") + title)
            .help(expanded ? "收起详情" : "展开详情与设置")
            .accessibilityIdentifier("device." + key + ".more")
    }
}

struct DeviceChevron: View {
    let open: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold))
            .foregroundStyle(XuyuPalette(scheme).quiet)
    }
}

struct DeviceDisclosure<Content: View>: View {
    let title: String
    let symbol: String
    let key: String
    var rowHeight: CGFloat = 46
    @ViewBuilder let detail: () -> Content
    @Environment(\.colorScheme) private var scheme
    @State private var expanded = false

    var body: some View {
        let palette = XuyuPalette(scheme)
        VStack(alignment: .leading, spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 11) {
                    Image(systemName: symbol).frame(width: 20).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.accent).accessibilityHidden(true)
                    Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                    Spacer(minLength: 2)
                    DeviceChevron(open: expanded)
                }.frame(minHeight: rowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("device." + key)
                .accessibilityHint(expanded ? "收起" : "展开")
            if expanded {
                VStack(alignment: .leading, spacing: 11) { detail() }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2).padding(.bottom, 16)
            }
        }
    }
}

/// Short diagnosis for the row. Keep the entire provider message available
/// underneath it, including file warnings that are not network errors.
struct CloudSummary {
    var status: String
    var message: String
    var tone: LinkTone

    @MainActor init(_ store: TimeStore) {
        if store.localFailure != nil {
            status = "不可用"
            message = "请先检查本机账本。"
            tone = .problem
        } else if !store.enabled {
            status = "未开启"
            #if os(macOS)
            message = "通过共享文件夹与 iPhone 交换记录"
            #else
            message = "选择 iCloud 云盘中的「快捷指令 → Xuyu」"
            #endif
            tone = .normal
        } else if let note = store.syncNote {
            tone = .warning
            if note == DriveExchange.quotaWarning {
                status = "空间已满"
                message = "请腾出云盘空间，或改用附近同步"
            } else if note.hasPrefix("iCloud 尚未上传") {
                status = "尚未上传"
                message = "请检查 iCloud 账户和网络连接"
            } else if note.hasPrefix("仍在等待云盘访问") {
                status = "等待授权"
                message = "请查看系统提示，或重新选择同步文件夹"
            } else if note == LedgerError.missingFolder.localizedDescription {
                status = "无法访问"
                message = "请重新选择「快捷指令 → Xuyu」文件夹"
            } else if note.contains("正在下载") {
                status = "正在下载"
                message = note
                tone = .normal
            } else {
                status = "待检查"
                message = "展开查看同步详情"
            }
        } else if store.syncing || store.pendingUpload > 0 {
            status = store.syncing ? "正在读写" : "等待上传"
            message = store.pendingUpload > 0 ? "\(store.pendingUpload) 个文件等待上传" : "正在检查共享文件夹"
            tone = .normal
        } else if let time = store.lastExchange {
            status = "目录可用"
            message = "最近读写 " + TimeText.day(time) + " " + TimeText.clock(time)
            tone = .ready
        } else {
            status = "等待访问"
            message = "正在准备共享文件夹"
            tone = .normal
        }
    }
}
