import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

/// The popover has one intrinsic height. The hosting panel constrains it to
/// the current screen, including when a new notice appears while it is open.
struct StatusMenu: View {
    @ObservedObject var store: TimeStore
    let dashboard: (Int) -> Void
    let edit: (EditorRequest) -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var colors: XuyuPalette { XuyuPalette(scheme) }

    var body: some View {
        let day = store.ledger.day(store.ledger.now)
        VStack(alignment: .leading, spacing: 11) {
            header
            XuyuCard(padding: 8) {
                CategoryGrid(store: store)
            }
            notices
            summary(day)
            actions(day)
        }
        .padding(.horizontal, 13)
        .padding(.bottom, 11)
        .frame(maxWidth: MenuPlacement.preferredWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment: .topLeading) {
            // On a narrow screen, crop the far ridge instead of pulling the
            // birds and sun into the pause control or a long timer.
            MistLandscape(compact: true)
                .frame(minWidth: MenuPlacement.preferredWidth)
                .frame(height: 110)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0.26),
                                             .init(color: .black.opacity(0.28), location: 0.50),
                                             .init(color: .black, location: 0.66)],
                                     startPoint: .leading, endPoint: .trailing))
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.68),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        }
        .background(colors.paper)
        .foregroundStyle(colors.title, colors.quiet)
        .tint(colors.accent)
        .environment(\.locale, Locale(identifier: "zh_CN"))
    }

    private var header: some View {
        let current = store.ledger.current
        let idle = current.activity == .untracked
        let title = idle ? (current.start == nil ? "须臾" : "已暂停") : current.activity.title
        let subtitle = current.originDescription
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 20, weight: .semibold))
                    .fixedSize().accessibilityAddTraits(.isHeader)
                if !idle {
                    TimelineView(.periodic(from: .now, by: 10)) { context in
                        let date = store.isExample ? store.ledger.now : context.date
                        let elapsed = current.elapsed(at: date)
                        Text(TimeText.stopwatch(elapsed))
                            .font(.system(size: 28, weight: .medium, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            .accessibilityLabel("已记录 " + TimeText.length(elapsed))
                            .accessibilityIdentifier("menu.elapsed")
                    }
                    Button { store.switchTo(.untracked) } label: {
                        Image(systemName: "pause.fill").font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(XuyuIconButton())
                    .accessibilityLabel("暂停记录").accessibilityIdentifier("menu.pause")
                    .help("暂停记录，空白可稍后补记")
                }
            }
            .frame(height: 34)
            HStack(spacing: 5) {
                Image(systemName: "clock").font(.system(size: 11)).accessibilityHidden(true)
                Text(subtitle).lineLimit(1).monospacedDigit()
                    .accessibilityIdentifier("timer.origin")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(colors.quiet).help(subtitle)
        }
        .padding(.leading, 8)
        .padding(.trailing, 88)
        .padding(.top, 16)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var notices: some View {
        if let failure = store.message ?? store.localFailure {
            Button { dashboard(3) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text(failure == DriveExchange.quotaWarning ? "iCloud 空间已满，记录已留在本机" : failure)
                        .multilineTextAlignment(.leading).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    chevron
                }
                .font(.system(size: 12))
                .foregroundStyle(colors.amber)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(colors.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(PressStyle()).help(failure)
            .accessibilityLabel(failure).accessibilityHint("打开设备与同步")
        }
        if let hint = store.ledger.pending.first {
            Button { dashboard(2) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "location.fill").accessibilityHidden(true)
                    Text(hint.title)
                    Text(TimeText.length(hint.duration)).monospacedDigit().foregroundStyle(colors.quiet)
                    Spacer(minLength: 1)
                    Text("核对")
                    chevron
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(colors.accent)
                .padding(.horizontal, 13).padding(.vertical, 10)
                .background(colors.accent.opacity(colors.dark ? 0.13 : 0.075), in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(PressStyle()).accessibilityIdentifier("menu.review")
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true)
    }

    private func summary(_ day: DayReport) -> some View {
        XuyuCard(padding: 15) {
            VStack(alignment: .leading, spacing: 12) {
                Button { dashboard(0) } label: {
                    HStack(spacing: 7) {
                        Text("今日累计").font(.system(size: 14, weight: .semibold))
                        Text(TimeText.length(day.recorded, compact: true))
                            .font(.system(size: 13, weight: .medium)).monospacedDigit()
                            .foregroundStyle(colors.quiet)
                        Spacer(minLength: 2)
                        HStack(spacing: 3) {
                            Text("时间线")
                            chevron
                        }
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(colors.accent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("打开今天的时间线")
                .accessibilityIdentifier("menu.timeline")
                DayStrip(day: day, height: 12)
                TotalsGrid(totals: day.totals, compact: true)
            }
        }
    }

    private func actions(_ day: DayReport) -> some View {
        HStack(spacing: 8) {
            Button { dashboard(3) } label: {
                DeviceStatus(store: store, palette: colors).frame(minHeight: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("设备与同步 · " + store.syncLabel)
            .accessibilityIdentifier("menu.devices")
            .frame(maxWidth: .infinity, alignment: .leading)
            let undo = "撤销" + (store.ledger.lastAction?.actionTitle ?? "上一步")
            Button { store.undo() } label: {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(XuyuIconButton()).disabled(store.ledger.lastAction == nil)
            .help(undo).accessibilityLabel(undo).accessibilityIdentifier("menu.undo")
            Button { edit(EditorRequest(day: day)) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").accessibilityHidden(true)
                    Text("补记")
                }
            }
            .fixedSize().buttonStyle(XuyuButton(primary: true, compact: true))
            .help("补记一段活动").accessibilityIdentifier("menu.edit")
            Menu {
                Button("统计分析") { dashboard(1) }
                Button("核对漏记") { dashboard(2) }
                Button("设备与设置…") { dashboard(3) }
                Divider()
                Button("刷新云盘") { store.refresh(); store.synchronize() }
                Button("退出须臾") { close() }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 17))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("更多").accessibilityLabel("更多").accessibilityIdentifier("menu.more")
        }
        .padding(.horizontal, 5)
    }
}
