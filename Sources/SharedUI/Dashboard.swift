import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

struct Dashboard: View {
    @ObservedObject var store: TimeStore
    var body: some View {
        #if os(macOS)
        VStack(spacing:0) {
            HStack(spacing:12) {
                Label("须臾",systemImage:"clock.badge.checkmark").font(.title2.weight(.semibold))
                    .foregroundStyle(colors.title)
                Spacer()
                Picker("页面",selection:$store.page) {
                    Text("时间线").tag(0)
                    Text("统计分析").tag(1)
                    Text("待核对" + (store.ledger.reviewCount == 0 ? "" : " \(store.ledger.reviewCount)")).tag(2)
                    Text("设备").tag(3)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:375)
                Spacer()
                Button { store.refresh(); store.synchronize() } label: { Image(systemName:"arrow.triangle.2.circlepath") }
                    .buttonStyle(XuyuIconButton()).accessibilityLabel("刷新共享文件夹")
                    .help("刷新共享文件夹").disabled(store.syncing)
                Button { store.undo() } label: { Image(systemName:"arrow.uturn.backward") }
                    .buttonStyle(XuyuIconButton()).accessibilityLabel("撤销")
                    .disabled(store.ledger.lastAction == nil)
                    .help("撤销" + (store.ledger.lastAction?.actionTitle ?? ""))
            }.padding(.horizontal,22).padding(.vertical,11).background(colors.card)
            Rectangle().fill(colors.line).frame(height: 1)
            GeometryReader { viewport in
                let inset: CGFloat = viewport.size.height < 560 ? 14 : 22
                if store.page == 1 {
                    AnalyticsPanel(store: store, topInset: inset)
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            switch store.page {
                            case 3: Connections(store: store, viewportHeight: viewport.size.height)
                            case 2: ReviewPanel(store: store)
                            default: DayPanel(store: store)
                            }
                        }
                        .frame(maxWidth: 840).padding(.horizontal, 22)
                        .padding(.vertical, inset)
                        .frame(maxWidth: .infinity)
                    }.background(colors.paper).id(store.page)
                }
            }
        }
        .frame(minWidth:630,minHeight:530)
        .background(colors.paper)
        .modifier(EditorPresenter(store:store))
        #else
        TabView(selection:$store.page) {
            mobile("今天","sun.max.fill") { DayPanel(store:store) }.tag(0)
            AnalyticsPanel(store:store).tabItem { Label("统计",systemImage:"chart.bar.fill") }.tag(1)
            mobile("核对","checklist") { ReviewPanel(store:store) }.tag(2).badge(store.ledger.reviewCount)
            NavigationStack {
                ScrollView {
                    Connections(store:store).padding(.horizontal, 15).padding(.vertical, 10)
                }.background(colors.paper)
                    .refreshable { store.refresh(); store.synchronize() }
                    .toolbar(.hidden, for: .navigationBar)
            }.tabItem { Label("设备", systemImage: "iphone.and.arrow.forward") }.tag(3)
        }.modifier(EditorPresenter(store:store))
        #endif
    }
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    #if os(iOS)
    private func mobile<C:View>(_ name: String, _ symbol: String,@ViewBuilder content: () -> C) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:14) { content() }.padding(.horizontal,15).padding(.vertical,10)
            }
            .background(colors.paper)
            .refreshable { store.refresh(); store.synchronize() }
            .navigationTitle("须臾")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    Button { store.undo() } label: { Label("撤销",systemImage:"arrow.uturn.backward") }.disabled(store.ledger.lastAction == nil)
                }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { store.editor = EditorRequest(day:store.ledger.day(store.selectedDay)) } label: { Label("补记",systemImage:"plus") }
                }
            }
        }.tabItem { Label(name,systemImage:symbol) }
    }
    #endif
}

private struct EditorPresenter: ViewModifier {
    @ObservedObject var store: TimeStore
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .environment(\.locale,Locale(identifier:"zh_CN"))
            .tint(XuyuPalette(scheme).accent)
            .sheet(item:$store.editor) { row in EntryEditor(store:store,request:row) }
            .alert("须臾",isPresented:Binding(get:{ store.message != nil },set:{ if !$0 { store.message = nil } })) {
                Button("知道了",role:.cancel) {}
            } message: { Text(store.message ?? "") }
    }
}

struct DeviceStatus: View {
    @ObservedObject var store: TimeStore
    var palette: XuyuPalette? = nil
    var body: some View {
        let warning = store.localFailure != nil || store.syncNote != nil
        let color: Color = warning ? (palette?.amber ?? .orange) : (palette?.quiet ?? .secondary)
        Label(store.syncLabel,systemImage:warning ? "exclamationmark.icloud" : (store.enabled ? "icloud" : (store.nearby.active ? "wifi" : "internaldrive")))
            .font(.system(size:12,weight:.medium)).foregroundStyle(color)
            .lineLimit(1).minimumScaleFactor(0.83)
    }
}

private struct DayNavigator: View {
    @ObservedObject var store: TimeStore
    @State private var calendarOpen = false
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    private var title: String {
        let cal = store.ledger.calendar
        let when = store.selectedDay
        let year = cal.isDate(when, equalTo: store.ledger.now, toGranularity: .year) ? "" :
            "\(cal.component(.year, from: when))年"
        return year + TimeText.day(when, calendar: cal)
    }

    var body: some View {
        #if os(macOS)
        XuyuBanner {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    XuyuPageTitle("时间线")
                    selection
                }
                Spacer(minLength: 0)
                Button { store.editor = EditorRequest(day: store.ledger.day(store.selectedDay)) } label: {
                    Label("补记", systemImage: "plus")
                }
                .buttonStyle(XuyuButton(primary: true)).fixedSize().accessibilityIdentifier("timeline.add")
            }
        }
        #else
        selection.frame(maxWidth: .infinity)
        #endif
    }

    private var selection: some View {
        HStack(spacing: 8) {
            XuyuDateArrow(forward: false, period: "天") { change(-1) }.accessibilityIdentifier("timeline.previous")
            #if os(macOS)
            Button { calendarOpen.toggle() } label: {
                HStack(spacing: 5) {
                    Text(title).monospacedDigit()
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }.frame(minHeight: 26).contentShape(Rectangle())
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(colors.quiet)
            .buttonStyle(.plain).help("跳到日期").accessibilityIdentifier("timeline.calendar")
            #else
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(colors.title)
                .lineLimit(1).minimumScaleFactor(0.75).monospacedDigit()
                .onTapGesture { calendarOpen.toggle() }
            #endif
            XuyuDateArrow(forward: true, period: "天") { change(1) }
                .disabled(store.isToday).accessibilityIdentifier("timeline.next")
            #if os(iOS)
            Spacer(minLength: 0)
            #endif
            if !store.isToday {
                Button("今天") { store.selectedDay = store.ledger.now }
                    .buttonStyle(.plain).font(.subheadline.weight(.medium))
                    .foregroundStyle(colors.accent).fixedSize().accessibilityIdentifier("timeline.today")
            }
            #if os(iOS)
            Button { calendarOpen.toggle() } label: {
                Image(systemName: "calendar").frame(width: 38, height: 40)
            }.buttonStyle(.plain).foregroundStyle(colors.accent)
                .accessibilityLabel("跳到日期").accessibilityIdentifier("timeline.calendar")
            #endif
        }
        .popover(isPresented: $calendarOpen) {
            DatePicker("日期", selection: $store.selectedDay, in: ...store.ledger.now, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().padding().frame(minWidth: 290)
                .onChange(of: store.selectedDay) { _, _ in calendarOpen = false }
                #if os(iOS)
                .presentationDetents([.medium, .large])
                #endif
        }
    }

    private func change(_ delta: Int) {
        guard let result = store.ledger.calendar.date(byAdding: .day, value: delta, to: store.selectedDay) else { return }
        store.selectedDay = min(result, store.ledger.now)
    }
}

struct DayPanel: View {
    @ObservedObject var store: TimeStore
    @State var showHandoffs = false
    @State private var showMerges = false
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }

    var body: some View {
        let report = store.ledger.day(store.selectedDay)
        #if os(macOS)
        DayNavigator(store: store)
        if store.isToday {
            XuyuCard(padding: 11) {
                VStack(spacing: 10) {
                    CurrentRow(store: store).padding(.horizontal, 7).padding(.top, 5)
                    Rectangle().fill(colors.line).frame(height: 1).padding(.horizontal, 7)
                    CategoryGrid(store: store, columns: 8)
                }
            }
            if let hint = store.ledger.pending.first { SuggestionBlock(store: store, hint: hint, compact: true) }
        }
        HStack(alignment: .top, spacing: 16) {
            history(report)
            DayDistribution(report: report)
        }
        #else
        XuyuBanner { CurrentRow(store: store) }
        XuyuCard(padding: 9) {
            VStack(spacing: 7) {
                CategoryGrid(store: store)
                Button { store.page = 3 } label: {
                    HStack {
                        DeviceStatus(store: store, palette: colors)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(colors.quiet)
                    }.padding(.horizontal, 10).frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint("设备与同步")
            }
        }
        if let hint = store.ledger.pending.first { SuggestionBlock(store: store, hint: hint, compact: true) }
        DayNavigator(store: store)
        DayDistribution(report: report)
        history(report)
        #endif
    }

    private func history(_ report: DayReport) -> some View {
        let merges = store.ledger.shortActivityMerges.filter { $0.end > report.range.start && $0.start < report.until }
        let handoffs = store.ledger.handoffs.filter { report.range.start <= $0.time && $0.time < report.range.end }
        return XuyuCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("时段明细").font(.headline).foregroundStyle(colors.title).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 2)
                    if !merges.isEmpty {
                        Button { showMerges.toggle() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.merge")
                                Text("已合并 \(merges.count) 段")
                                Image(systemName: showMerges ? "chevron.up" : "chevron.down").font(.caption2)
                            }
                            .font(.caption.weight(.medium)).foregroundStyle(colors.accent)
                            .padding(.horizontal, 10).frame(minHeight: 30)
                            .background(colors.accent.opacity(0.08), in: Capsule())
                        }.buttonStyle(.plain).accessibilityIdentifier("timeline.merges")
                            .accessibilityHint(showMerges ? "收起合并详情" : "查看短活动的去向")
                    }
                }
                if !handoffs.isEmpty { HandoffDetails(items: handoffs, expanded: $showHandoffs) }
                if !merges.isEmpty && showMerges {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("不足 \(Ledger.minimumActivityMinutes) 分钟的活动在结束后并入前一项。原始记录已保留。")
                            .fixedSize(horizontal: false, vertical: true).foregroundStyle(colors.quiet)
                        ForEach(merges.reversed()) { merge in
                            HStack(spacing: 7) {
                                Text((merge.start < report.range.start ? "前一日 " : "") + TimeText.clock(merge.start))
                                    .monospacedDigit().foregroundStyle(colors.quiet)
                                Text(merge.activity.title + " → " + merge.into.title)
                                    .accessibilityIdentifier("timeline.merge.detail")
                                Spacer(minLength: 0)
                                Text(merge.duration < 1 ? "不足 1 秒" : TimeText.stopwatch(merge.duration, precise: true))
                                    .monospacedDigit()
                            }
                        }
                    }.font(.subheadline).padding(12)
                        .background(colors.inset, in: RoundedRectangle(cornerRadius: 12))
                }
                if !report.hasData {
                    Text(store.isToday ? "选一项活动开始记录，之前的时间可以稍后补记。" : "这天还没有活动记录，点击空白时段可以补记。")
                        .font(.subheadline).foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    ForEach(report.spans.reversed()) { part in
                        TimelineRow(part: part, endLabel: report.endLabel(part), last: part.id == report.spans.first?.id) {
                            var edit = part
                            if !report.hasData { edit.activity = .work }
                            store.editor = EditorRequest(edit, replacing: report.hasData)
                        }
                    }
                }
            }
        }
        .onChange(of: report.id) { _, _ in showHandoffs = false; showMerges = false }
    }
}

private struct TimelineRow: View {
    let part: Span
    let endLabel: String
    let last: Bool
    let edit: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @State private var hover = false

    var body: some View {
        let colors = XuyuPalette(scheme)
        let title = part.activity == .untracked ? "未记录" : part.activity.title
        let time = TimeText.clock(part.start) + " – " + endLabel
        let duration = TimeText.length(part.duration)
        return Button(action: edit) {
            HStack(spacing: 11) {
                IconBlock(activity: part.activity, size: 32)
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) :
                    AnyLayout(HStackLayout(spacing: 7))
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(title).font(.body.weight(.medium)).foregroundStyle(colors.title).fixedSize()
                            if !part.note.isEmpty {
                                Text(part.note).font(.caption).lineLimit(1).foregroundStyle(colors.quiet)
                            }
                        }
                        Text(time).monospacedDigit().font(.caption).foregroundStyle(colors.quiet)
                    }
                    if !type.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(duration).monospacedDigit().font(.subheadline.weight(.medium))
                        .foregroundStyle(colors.title).fixedSize()
                }
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(colors.quiet.opacity(0.72))
            }
            .padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .background { if hover { RoundedRectangle(cornerRadius: 11).fill(colors.inset).padding(.horizontal, -7) } }
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }.help(part.note.isEmpty ? "修改时段" : part.note)
        .accessibilityLabel([title, part.note, time, duration].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityHint("编辑此时段")
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(colors.line).frame(height: 0.6).padding(.leading, 43) }
        }
    }
}

private struct DayDistribution: View {
    let report: DayReport
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let colors = XuyuPalette(scheme)
        XuyuCard {
            VStack(alignment: .leading, spacing: 15) {
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                      : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    Text("时间分布").font(.headline).foregroundStyle(colors.title).accessibilityAddTraits(.isHeader)
                    if !size.isAccessibilitySize { Spacer(minLength: 2) }
                    Text("已记录 " + TimeText.length(report.recorded)).font(.subheadline)
                        .monospacedDigit().foregroundStyle(colors.quiet)
                }
                DayStrip(day: report, height: 14)
                #if os(macOS)
                let items = Activity.allCases.filter { $0 == .work || $0 == .commute || report[$0] > 0 }
                VStack(spacing: 14) {
                    ForEach(items) { item in
                        HStack(spacing: 9) {
                            Circle().fill(item.color).frame(width: 8, height: 8)
                            Text(item.title).foregroundStyle(colors.quiet)
                            Spacer(minLength: 2)
                            Text(TimeText.length(report[item])).fontWeight(.medium).monospacedDigit()
                                .foregroundStyle(colors.title)
                        }.font(.body).accessibilityElement(children: .combine)
                    }
                }
                #else
                TotalsGrid(totals: report.totals)
                #endif
            }
        }
    }
}

private struct HandoffDetails: View {
    let items: [DeviceHandoff]
    @Binding var expanded: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var size

    private var colors: XuyuPalette { XuyuPalette(scheme) }
    private func endLabel(_ end: Date, on day: Date) -> String {
        let prefix = calendar.isDate(end, inSameDayAs: day) ? "" :
            "\(calendar.component(.month, from: end))月\(calendar.component(.day, from: end))日 "
        return prefix + TimeText.clock(end, calendar: calendar)
    }
    private func activity(_ kind: Activity) -> String {
        kind == .untracked ? "暂停" : kind.title
    }

    var body: some View {
        let shortened = items.filter { $0.originalEnd != nil }.count
        VStack(alignment: .leading, spacing: 12) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "laptopcomputer.and.iphone")
                    Text("跨设备记录").fontWeight(.medium)
                    Spacer(minLength: 2)
                    Text(shortened > 0 ? "自动截断 \(shortened) 段" : "\(items.count) 次切换").font(.caption)
                    DeviceChevron(open: expanded)
                }.frame(minHeight: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(colors.accent)
            .accessibilityIdentifier("timeline.devices")
            .accessibilityHint(expanded ? "收起切换详情" : "查看两台设备的切换时间")
            if expanded {
                ForEach(items.reversed()) { row in
                    let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) :
                        AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                    layout {
                        Text(TimeText.clock(row.time)).font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(colors.title)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("\(row.from.title) \(activity(row.previous)) → \(row.to.title) \(activity(row.next))")
                                .fontWeight(.medium).foregroundStyle(colors.title)
                                .accessibilityIdentifier("timeline.device.transition")
                            if let end = row.originalEnd {
                                Text("\(row.previous.title)的结束时间从 \(endLabel(end, on: row.time)) 提前到 \(TimeText.clock(row.time))。")
                                    .font(.caption).foregroundStyle(colors.quiet)
                                    .accessibilityIdentifier("timeline.device.cut")
                            }
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                Text("先按活动开始时间划分时段，再合并不足 \(Ledger.minimumActivityMinutes) 分钟的活动。")
                    .font(.caption).foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.subheadline).padding(.horizontal, 12).padding(.vertical, expanded ? 12 : 8)
        .background(colors.accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ReviewPanel: View {
    @ObservedObject var store: TimeStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    private var colors: XuyuPalette { XuyuPalette(scheme) }

    var body: some View {
        let today = store.ledger.day(store.ledger.now)
        let count = store.ledger.reviewCount
        let edges = store.ledger.entries.filter { if case .boundary = $0.action { return true }; return false }.suffix(8)
        XuyuBanner {
            VStack(alignment: .leading, spacing: 10) {
                XuyuPageTitle("待核对")
                HStack(spacing: 6) {
                    Image(systemName: count > 0 ? "location" : (today[.untracked] > 0 ? "clock" : "checkmark.circle"))
                        .foregroundStyle(colors.accent)
                    Text(status(count, today: today))
                        .foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
                }.font(.subheadline)
            }
        }
        if count == 0 {
            noJourneys
        } else {
            ForEach(store.ledger.pending) { hint in SuggestionBlock(store: store, hint: hint) }
        }
        #if os(macOS)
        HStack(alignment: .top, spacing: 16) {
            gaps(today)
            if !edges.isEmpty { events(edges) }
        }
        #else
        gaps(today)
        if !edges.isEmpty { events(edges) }
        #endif
    }

    private func status(_ count: Int, today: DayReport) -> String {
        if count > 0 { return "\(count) 段通勤待确认" }
        if today[.untracked] > 0 { return "今天还有 " + TimeText.length(today[.untracked]) + " 未记录" }
        return "今天已记录 " + TimeText.length(today.recorded)
    }

    private var noJourneys: some View {
        XuyuCard {
            #if os(macOS)
            let layout = AnyLayout(HStackLayout(spacing: 14))
            #else
            let layout = AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            #endif
            layout {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(colors.accent)
                        .frame(width: 35, height: 35).background(colors.accent.opacity(0.1), in: Circle())
                    VStack(alignment: .leading, spacing: 6) {
                        Text("没有待确认的通勤").font(.headline).foregroundStyle(colors.title)
                        Text("在 iPhone 上设置家和公司后，漏记的往返行程会出现在这里。")
                            .font(.subheadline).foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                }
                #if os(macOS)
                Spacer(minLength: 0)
                #endif
                Button("查看设备设置") { store.page = 3 }
                    .buttonStyle(XuyuButton(compact: true)).fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("review.devices")
            }
        }
    }

    private func gaps(_ today: DayReport) -> some View {
        let periods = today.spans.filter { $0.activity == .untracked }
        return XuyuCard {
            VStack(alignment: .leading, spacing: 13) {
                let header = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                      : AnyLayout(HStackLayout())
                header {
                    Text("今天的空白时段").font(.headline).foregroundStyle(colors.title)
                    if !size.isAccessibilitySize { Spacer(minLength: 0) }
                    if !periods.isEmpty {
                        Text(TimeText.length(today[.untracked])).font(.subheadline).monospacedDigit().foregroundStyle(colors.quiet)
                    }
                }
                if periods.isEmpty {
                    Label("截至当前，所有时段都已有分类。", systemImage: "checkmark.circle")
                        .font(.subheadline).foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(periods) { item in
                    HStack(spacing: 6) {
                        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                      : AnyLayout(HStackLayout(spacing: 6))
                        layout {
                            Text("\(TimeText.clock(item.start)) – \(today.endLabel(item))")
                                .monospacedDigit().fontWeight(.medium).foregroundStyle(colors.title)
                            if size < .xxLarge { Spacer(minLength: 1) }
                            Text(TimeText.length(item.duration)).monospacedDigit().foregroundStyle(colors.quiet)
                        }
                        if size >= .xxLarge { Spacer(minLength: 1) }
                        Button("补记") {
                            store.editor = EditorRequest(Span(.life, from: item.start, to: item.end))
                        }.buttonStyle(XuyuButton(compact: true)).fixedSize()
                            .accessibilityIdentifier("review.fill." + TimeText.clock(item.start))
                    }.font(.subheadline)
                }
                if let action = store.ledger.lastAction {
                    Divider()
                    Button { store.undo() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                            Text("撤销上次" + action.actionTitle + " · " + TimeText.clock(action.timestamp))
                        }.font(.subheadline).frame(minHeight: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(colors.accent).accessibilityIdentifier("review.undo")
                }
            }
        }
    }

    private func events(_ edges: ArraySlice<Entry>) -> some View {
        XuyuCard {
            VStack(alignment: .leading, spacing: 15) {
                Text("最近的到达与离开").font(.headline).foregroundStyle(colors.title)
                ForEach(edges.reversed()) { entry in
                    if case .boundary(let boundary) = entry.action {
                        HStack(spacing: 9) {
                            Image(systemName: boundary.leaving ? "arrow.up.right" : "arrow.down.left")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(colors.accent)
                                .frame(width: 28, height: 28).background(colors.accent.opacity(0.09), in: Circle())
                            let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                          : AnyLayout(HStackLayout(spacing: 6))
                            layout {
                                Text(boundary.title).font(.subheadline.weight(.medium)).foregroundStyle(colors.title)
                                if size < .xxLarge { Spacer(minLength: 0) }
                                Text(TimeText.day(entry.timestamp) + "  " + TimeText.clock(entry.timestamp))
                                    .monospacedDigit().font(.caption).foregroundStyle(colors.quiet)
                            }
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
