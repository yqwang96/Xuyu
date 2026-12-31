import SwiftUI
import UniformTypeIdentifiers
#if SWIFT_PACKAGE
import TimeCore
#endif

/// The second tab owns its dates. Browsing previous months must not change
/// the date of a new entry on the Today tab.
struct AnalyticsPanel: View {
    @ObservedObject var store: TimeStore
    let topInset: CGFloat
    @State private var period: ReportPeriod = .week
    @State private var focus: ReportMetric = .workAndCommute
    @State private var anchor: Date?
    @State private var demo = false
    @State private var calendarOpen = false
    @State private var export: ReportCSV?
    @State private var exportOpen = false
    @State private var infoOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }

    init(store: TimeStore, topInset: CGFloat = 22) {
        self.store = store
        self.topInset = topInset
        #if DEBUG && targetEnvironment(simulator)
        if let mode = ProcessInfo.processInfo.environment["XUYU_ANALYTICS"] {
            _period = State(initialValue: ReportPeriod(rawValue: mode) ?? .week)
            _demo = State(initialValue: mode == "demo")
            if mode == "day" { _anchor = State(initialValue: AnalyticsExample.ledger.calendar.date(byAdding: .day, value: -3, to: AnalyticsExample.ledger.now)) }
            if mode == "commute" { _focus = State(initialValue: .category(.commute)) }
        }
        #endif
    }

    private var source: Ledger { demo ? AnalyticsExample.ledger : store.ledger }
    private var date: Date { min(anchor ?? source.now, source.now) }

    var body: some View {
        let report = TimeAnalysis(source, period: period, at: date)
        #if os(iOS)
        NavigationStack {
            content(report)
                .refreshable { if !demo { store.refresh(); store.synchronize() } }
                .toolbar(.hidden, for: .navigationBar)
        }
        .onChange(of: store.page) { _, page in if page != 1 && demo { preview(false) } }
        #else
        content(report)
        #endif
    }

    private func content(_ report: TimeAnalysis) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    controls(report).id("analytics-start")
                    if demo { previewBar }
                    if report.totals.recorded > 0 {
                        ReportCards(report: report, focus: $focus, readOnly: demo,
                                    open: { day in open(day, asMonth: report.period == .year) },
                                    openDay: { day in open(day, asMonth: false) },
                                    jump: { scrollToStart(proxy) })
                            .id(report.period.rawValue + String(report.range.start.timeIntervalSince1970))
                    } else {
                        StatisticsEmpty(period: period, current: report.ongoing, preview: demo,
                                        start: {
                                            if report.ongoing { store.showToday() }
                                            else { store.selectedDay = date; store.page = 0 }
                                        }, example: { preview(!demo) })
                    }
                    if report.totals.recorded > 0 {
                        Button { infoOpen = true } label: {
                            Label("统计口径", systemImage: "info.circle")
                                .font(.footnote).foregroundStyle(colors.quiet).frame(minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                }
                #if os(macOS)
                .frame(maxWidth: 840)
                .padding(.horizontal, 22).padding(.vertical, topInset)
                #else
                .padding(.horizontal, 15).padding(.top, 10).padding(.bottom, 16)
                #endif
                .frame(maxWidth: .infinity)
            }
            .background(colors.paper)
            #if DEBUG && targetEnvironment(simulator)
            .task {
                if let target = ProcessInfo.processInfo.environment["XUYU_ANALYTICS_SCROLL"] {
                    try? await Task.sleep(nanoseconds: 320_000_000)
                    proxy.scrollTo(target, anchor: .top)
                }
            }
            #endif
        }
        .sheet(isPresented: $calendarOpen) {
            ReportCalendar(date: date, now: source.now, go: { anchor = $0 })
        }
        .sheet(isPresented: $infoOpen) {
            ReportExplanation(report: report)
        }
        .fileExporter(isPresented: $exportOpen, document: export, contentType: .commaSeparatedText,
                      defaultFilename: "须臾-" + report.title) { result in
            export = nil
            if case .failure(let error) = result { store.message = error.localizedDescription }
        }
    }

    private func controls(_ report: TimeAnalysis) -> some View {
        VStack(spacing: 12) {
            XuyuBanner {
                #if os(macOS)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 18) {
                            XuyuPageTitle("统计分析")
                            periods
                        }
                        range(report)
                    }
                    Spacer(minLength: 1)
                    exportButton(report)
                }
                #else
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        XuyuPageTitle("统计分析")
                        Spacer()
                        exportButton(report)
                    }
                    range(report)
                }
                #endif
            }
            #if os(iOS)
            periods
            #endif
        }.padding(.bottom, 16)
    }

    private var periods: some View {
        #if os(macOS)
        HStack(spacing: 2) {
            ForEach(ReportPeriod.allCases) { item in
                Button { period = item } label: {
                    Text(item.title).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(item == period ? .white : colors.quiet)
                        .frame(width: 36, height: 26)
                        .background(item == period ? colors.button : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(item == period ? .isSelected : [])
                .accessibilityIdentifier("report.period." + item.rawValue)
            }
        }
        .padding(3).background(colors.card.opacity(0.9), in: Capsule())
        .overlay { Capsule().strokeBorder(colors.line, lineWidth: 0.6).allowsHitTesting(false) }
        .accessibilityElement(children: .contain).accessibilityLabel("统计周期")
        #else
        Picker("统计周期", selection: $period) {
            ForEach(ReportPeriod.allCases) { item in Text(item.title).tag(item) }
        }.pickerStyle(.segmented).labelsHidden()
        #endif
    }

    private func range(_ report: TimeAnalysis) -> some View {
        HStack(spacing: 8) {
            arrow(-1)
            Button { calendarOpen = true } label: {
                HStack(spacing: 5) {
                    Text(report.title).monospacedDigit().lineLimit(2)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.75)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                #if os(macOS)
                .font(.system(size: 13, weight: .medium)).frame(minHeight: 26)
                #else
                .font(.subheadline.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(maxWidth: .infinity, minHeight: 40)
                #endif
                .foregroundStyle(colors.title).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("选择日期或回到今天")
            .accessibilityLabel(report.title).accessibilityHint("选择日期或回到今天")
            .accessibilityIdentifier("report.range")
            arrow(1).disabled(report.ongoing)
        }
    }

    private func arrow(_ direction: Int) -> some View {
        XuyuDateArrow(forward: direction > 0, period: period.title) {
            let result = period.move(date, by: direction, in: source.calendar)
            let next = period.range(at: result, in: source.calendar)
            anchor = next.end > source.now ? nil : result
        }
        .accessibilityIdentifier(direction < 0 ? "report.previous" : "report.next")
    }

    @ViewBuilder private func exportButton(_ report: TimeAnalysis) -> some View {
        if demo {
            Button("退出示例") { preview(false) }
                .buttonStyle(XuyuButton(primary: true, compact: true))
        } else {
            Button {
                export = ReportCSV(source.csv(days: report.days))
                exportOpen = true
            } label: { Label("导出 CSV", systemImage: "square.and.arrow.up") }
            .disabled(report.totals.recorded == 0)
            .accessibilityLabel("导出明细 CSV").accessibilityIdentifier("report.export")
            .help("导出当前周期的时段明细")
            #if os(iOS)
            .labelStyle(.iconOnly).buttonStyle(XuyuIconButton())
            #else
            .buttonStyle(XuyuButton(primary: true)).fixedSize()
            #endif
        }
    }

    private var previewBar: some View {
        Label("示例数据，不会写入你的记录", systemImage: "eye")
            .font(.footnote).foregroundStyle(colors.accent)
            .padding(.bottom, 12)
    }
    private func preview(_ value: Bool) {
        demo = value
        period = .week
        anchor = nil
        focus = .workAndCommute
    }
    private func open(_ day: Date, asMonth: Bool) {
        if asMonth {
            period = .month
            anchor = day
        } else if demo {
            period = .day
            anchor = day
        } else {
            store.selectedDay = min(day, source.now)
            store.page = 0
        }
    }
    private func scrollToStart(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            proxy.scrollTo("analytics-start", anchor: .top)
        }
    }
}

private struct ReportCSV: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var data: Data
    init(_ csv: String) { data = Data(csv.utf8) }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct ReportCalendar: View {
    @Environment(\.dismiss) private var dismiss
    @State var date: Date
    let now: Date
    let go: (Date?) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 15) {
            HStack {
                Button("取消") { dismiss() }.buttonStyle(XuyuButton(compact: true))
                Spacer()
                Text("选择日期").font(.headline)
                Spacer()
                Button("完成") { go(date); dismiss() }.buttonStyle(XuyuButton(primary: true, compact: true))
            }
            DatePicker("日期", selection: $date, in: ...now, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
            Button("回到今天") { go(nil); dismiss() }.buttonStyle(XuyuButton(compact: true))
                .accessibilityIdentifier("report.today")
        }
        .padding(20).tint(XuyuPalette(scheme).accent)
        #if os(iOS)
        .presentationDetents([.height(500), .large])
        #else
        .frame(width: 380)
        #endif
    }
}

extension TimeAnalysis {
    var scope: String {
        switch period {
        case .day: "全天"
        case .week: "整周"
        case .month: "整月"
        case .year: "全年"
        }
    }

    func bucketIndex(at selection: Double?) -> Int? {
        guard let selection, selection.isFinite, selection > -0.5,
              selection < Double(buckets.count) - 0.5 else { return nil }
        let index = Int(selection.rounded())
        return buckets[index].future ? nil : index
    }

    func components(_ date: Date) -> DateComponents {
        calendar.dateComponents([.year, .month, .day, .weekday, .hour], from: date)
    }
    var title: String {
        let a = components(range.start)
        let z = components(range.end.addingTimeInterval(-1))
        switch period {
        case .day:
            return "\(a.year!)年\(a.month!)月\(a.day!)日"
        case .week:
            if a.year != z.year { return "\(a.year!)年\(a.month!)月\(a.day!)日 – \(z.year!)年\(z.month!)月\(z.day!)日" }
            if a.month != z.month { return "\(a.year!)年\(a.month!)月\(a.day!)日 – \(z.month!)月\(z.day!)日" }
            return "\(a.year!)年\(a.month!)月\(a.day!)日 – \(z.day!)日"
        case .month: return "\(a.year!)年\(a.month!)月"
        case .year: return "\(a.year!)年"
        }
    }
    var priorLabel: String {
        let label = period == .day ? "昨天" : "上" + period.title
        if ongoing { return label + "同期" }
        return period == .day ? "前一天" : label
    }
    func bucketName(_ bucket: TimeBucket) -> String {
        let a = components(bucket.id)
        switch period {
        case .day:
            let repeated = buckets.filter { calendar.component(.hour, from: $0.id) == a.hour }
            if repeated.count > 1, let index = repeated.firstIndex(where: { $0.id == bucket.id }) {
                return "\(a.hour!)时（第\(index + 1)次）"
            }
            let end = bucket.range.end == range.end ? "24:00" : TimeText.clock(bucket.range.end, calendar: calendar)
            return TimeText.clock(bucket.id, calendar: calendar) + " – " + end
        case .week, .month: return TimeText.day(bucket.id, calendar: calendar)
        case .year: return "\(a.month!)月"
        }
    }
}

private struct ReportExplanation: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let report: TimeAnalysis
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("统计口径").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(XuyuButton(primary: true, compact: true))
            }.padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    row("记录范围", "按本地时间从零点分日，每周从周一开始。跨天记录会拆分到对应的日期。未到的时间不会计入空白。")
                    row("工作与通勤", "两项时长相加。手动补记、撤销和已确认的通勤都会参与计算。待核对的建议暂不计入。")
                    row("占比与日均", "分类占比以已记录的时间为分母。「全部活动」的日均按有记录的天数计算，包括今天已记录的部分。时长按秒相加后显示到分钟。")
                    row("活动规律", "这里的日均只计有这项活动的日期。例如有 5 天工作、周末只记了生活，就按 5 天算日均工作。相邻的同类活动算一段，跨夜或更换标签不会拆段。只统计所选周期以内的部分。")
                    if let previous = report.previous, let range = report.previousRange, previous.recorded > 0 {
                        let full = range.end == report.range.start
                        let end = TimeText.day(full ? range.end.addingTimeInterval(-1) : range.end, calendar: report.calendar) +
                            (full ? " 24:00" : " " + TimeText.clock(range.end, calendar: report.calendar))
                        row("与\(report.priorLabel)比较", "对比范围从\(TimeText.day(range.start, calendar: report.calendar))开始，到\(end)为止。这段时间共记录\(TimeText.length(previous.recorded))，未记录\(TimeText.length(previous[.untracked]))。任一周期有空白时只展示上个周期已记时长。")
                    } else {
                        row("同期比较", "当前周期只与上个周期同一时刻前的记录比较。两边有一边没记录，或上个周期没有对应日期时，不展示差值。")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(22).tint(XuyuPalette(scheme).accent)
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(width: 440, height: 410)
        #endif
    }
    private func row(_ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
