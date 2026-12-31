import SwiftUI
import Charts
#if SWIFT_PACKAGE
import TimeCore
#endif

/// One chart, driven by the same time slices as the distribution and timeline.
struct TrendCard: View {
    let report: TimeAnalysis
    @Binding var focus: ReportMetric
    var open: (Date) -> Void
    @Binding var selection: Double?
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }

    private var selected: Int? {
        report.bucketIndex(at: selection)
    }
    private var totals: TimeTotals {
        guard let selected else { return report.totals }
        return report.buckets[selected].totals
    }

    var body: some View {
        StatisticsCard {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    let header = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
                    header {
                        metricPicker
                        if !size.isAccessibilitySize { Spacer(minLength: 0) }
                        if let selected {
                            Button { selection = nil } label: {
                                HStack(spacing: 5) {
                                    Text(report.bucketName(report.buckets[selected]))
                                    Image(systemName: "xmark.circle.fill")
                                }.font(.footnote.weight(.medium)).foregroundStyle(colors.accent)
                            }.buttonStyle(.plain).accessibilityHint("返回整个周期")
                                .accessibilityIdentifier("report.clearSelection")
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .lastTextBaseline, spacing: 8) {
                            amount.fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                            comparison.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 4) { amount; comparison }
                    }
                }
                if report.totals.duration(focus) == 0 {
                    VStack(spacing: 8) {
                        Text("这段时间没有\(focus.title)记录").font(.subheadline).foregroundStyle(colors.quiet)
                        Button("查看全部活动") { focus = .recorded }.buttonStyle(.plain)
                            .font(.subheadline.weight(.medium)).foregroundStyle(colors.accent)
                    }.frame(maxWidth: .infinity, minHeight: 125)
                } else {
                    TrendChart(report: report, focus: focus, selected: selected, selection: $selection)
                        .frame(height: size.isAccessibilitySize ? 206 : 154)
                }
                Divider()
                caption
                if let selected, report.period != .day {
                    Button {
                        open(report.buckets[selected].id)
                    } label: {
                        HStack {
                            Text(report.period == .year ? "查看这个月" : "查看当天时间线")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.frame(minHeight: 34).contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.subheadline).foregroundStyle(colors.accent)
                        .accessibilityIdentifier("report.openBucket")
                }
            }
        }
        .onChange(of: focus) { _, _ in selection = nil }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selected)
        #endif
    }

    private var metricPicker: some View {
        Menu {
            Picker("统计项目", selection: $focus) {
                Label("工作与通勤", systemImage: "briefcase").tag(ReportMetric.workAndCommute)
                Label("全部活动", systemImage: "chart.pie").tag(ReportMetric.recorded)
                Divider()
                ForEach(Activity.buttons) { item in
                    Label(item.title, systemImage: item.symbol).tag(ReportMetric.category(item))
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Text(focus.title).font(.headline)
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(colors.accent)
            }.foregroundStyle(colors.title).padding(.vertical, 2)
        }
        .menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
        .accessibilityLabel("统计项目，" + focus.title)
        .accessibilityIdentifier("report.metric")
    }

    @ViewBuilder private var amount: some View {
        if totals.recorded == 0 {
            Text("未记录").font(.title.bold()).foregroundStyle(.secondary)
        } else {
            DurationDisplay(duration: totals.duration(focus))
        }
    }

    @ViewBuilder private var comparison: some View {
        if selected == nil, let difference = report.difference(focus), let previous = report.previous,
           report.totals.duration(focus) > 0 || previous.duration(focus) > 0 {
            let absolute = abs(difference)
            let detail = absolute < 60 ? (absolute == 0 ? "持平" : "相差不足1分") :
                (difference > 0 ? "多 " : "少 ") + TimeText.length(absolute, compact: true)
            let gaps = report.totals[.untracked] > 0 || previous[.untracked] > 0
            HStack(spacing: 4) {
                Text(gaps ? report.priorLabel + "已记" : "比" + report.priorLabel)
                Text(gaps ? TimeText.length(previous.duration(focus), compact: true) : detail).fontWeight(.medium)
            }
            .font(.footnote).monospacedDigit().foregroundStyle(colors.quiet)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var caption: some View {
        let detail = selected == nil ? report.recordedDays : (totals.recorded > 0 ? 1 : 0)
        let duration = totals.duration(focus)
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) :
            AnyLayout(HStackLayout(alignment: .center, spacing: 0))
        layout {
            if focus == .workAndCommute {
                legend(.work)
                separator
                legend(.commute)
            } else {
                if focus == .recorded {
                    statistic("记录率", ratioText(totals.coverage))
                } else {
                    statistic("占已记录", totals.recorded > 0 ? ratioText(duration / totals.recorded) : "—")
                }
                separator
                if selected == nil && report.period != .day {
                    if case .category(let activity) = focus {
                        statistic("记录天数", "\(report.pattern(for: activity).activeDays)天")
                    } else {
                        statistic("日均", detail > 0 ? TimeText.length(duration / Double(detail), compact: true) : "—")
                    }
                } else {
                    statistic("未记录", TimeText.length(totals[.untracked], compact: true))
                }
            }
        }
    }

    @ViewBuilder private var separator: some View {
        if size < .xxLarge { Divider().frame(height: 28).padding(.horizontal, 14) }
    }
    private func legend(_ kind: Activity) -> some View {
        Button { focus = .category(kind) } label: {
            statistic(kind.title, totals.recorded == 0 ? "—" : TimeText.length(totals[kind], compact: true), color: kind.color)
        }.buttonStyle(.plain).accessibilityHint("只看" + kind.title)
            .accessibilityIdentifier("report.legend." + kind.rawValue)
    }
    private func statistic(_ label: String, _ text: String, color: Color? = nil) -> some View {
        let key = HStack(spacing: 6) {
            if let color { Circle().fill(color).frame(width: 9, height: 9) }
            Text(label).font(.subheadline).foregroundStyle(colors.quiet)
        }.fixedSize()
        let value = Text(text).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
        return HStack(spacing: 3) {
            key
            Spacer(minLength: 0)
            value.lineLimit(1).minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

private struct DurationDisplay: View {
    let duration: TimeInterval
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @ScaledMetric(relativeTo: .largeTitle) private var large: CGFloat = 34
    #else
    @ScaledMetric(relativeTo: .largeTitle) private var large: CGFloat = 42
    #endif

    var body: some View {
        let minutes = Int(max(0, duration)) / 60
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            if minutes == 0 && duration > 0 {
                Text("不足").font(.headline).foregroundStyle(.secondary)
                number(1, unit: "分钟")
            } else {
                if minutes >= 60 { number(minutes / 60, unit: "小时") }
                if minutes < 60 || minutes % 60 != 0 {
                    number(minutes % 60, unit: minutes < 60 ? "分钟" : "分").padding(.leading, minutes >= 60 ? 8 : 0)
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .accessibilityElement(children: .ignore).accessibilityLabel(TimeText.length(duration))
    }
    private func number(_ value: Int, unit: String) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 3) {
            Text(String(value)).font(.system(size: large, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
            Text(unit).font(.subheadline.weight(.medium)).foregroundStyle(XuyuPalette(scheme).quiet)
        }
    }
}

private struct TrendChart: View {
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    let report: TimeAnalysis
    let focus: ReportMetric
    let selected: Int?
    @Binding var selection: Double?
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private struct Column: Identifiable {
        let id: Int
        let name: String
        let parts: [Part]
    }
    private struct Part: Identifiable {
        let id: Activity
        let from: Double
        let to: Double
        let last: Bool
    }

    private var columns: [Column] {
        let series: [Activity]
        switch focus {
        case .workAndCommute: series = [.work, .commute]
        case .category(let kind): series = [kind]
        case .recorded: series = Activity.buttons
        }
        return report.buckets.enumerated().map { i, bucket in
            let included = series.filter { bucket.totals[$0] > 0 }
            var sum = 0.0
            let parts = included.map { kind in
                let from = sum
                sum += bucket.totals[kind]
                return Part(id: kind, from: from, to: sum, last: kind == included.last)
            }
            return Column(id: i, name: report.bucketName(bucket), parts: parts)
        }
    }

    private var xMarks: [Double] {
        let small = type.isAccessibilitySize
        switch report.period {
        case .week: return Array(stride(from: 0.0, through: 6, by: small ? 2 : 1))
        case .year: return Array(stride(from: 0.0, to: Double(report.buckets.count), by: small ? 3 : 2))
        case .month: return (small ? [0, 9, 19] : [0, 4, 9, 14, 19, 24, 29]).filter { Int($0) < report.buckets.count }
        case .day: return report.buckets.indices.compactMap { i in
            let hour = report.calendar.component(.hour, from: report.buckets[i].id)
            return hour % (small ? 8 : 6) == 0 ? Double(i) : nil
        }
        }
    }

    private func label(_ i: Int) -> String {
        guard report.buckets.indices.contains(i) else { return "" }
        let components = report.components(report.buckets[i].id)
        switch report.period {
        case .day: return "\(components.hour!)时"
        case .week: return ["日", "一", "二", "三", "四", "五", "六"][components.weekday! - 1]
        case .month: return "\(components.day!)"
        case .year: return "\(components.month!)月"
        }
    }

    private func ticks(_ peak: TimeInterval) -> [Double] {
        let minutes = [1, 2, 5, 10, 15, 20, 30].map { Double($0 * 60) }
        let hours = [1, 2, 3, 4, 6, 8, 10, 12, 16, 20, 30, 40, 50, 60, 80, 100, 150, 200, 250, 300].map { Double($0 * 3600) }
        let step = (minutes + hours).first { $0 * 3 >= max(peak, 60 * 3) } ?? 3600 * 300
        if step * 2 >= max(peak, 60 * 3) { return [0, step, 2 * step] }
        return [0, step, 2 * step, 3 * step]
    }

    var body: some View {
        let data = columns
        let ticks = ticks(data.map { $0.parts.last?.to ?? 0 }.max() ?? 0)
        let radius: CGFloat = report.period == .week ? 5 : 2.5
        Chart(data) { column in
            if selected == column.id {
                RectangleMark(xStart: .value("时段", Double(column.id) - 0.47),
                              xEnd: .value("时段", Double(column.id) + 0.47),
                              yStart: .value("累计", 0.0), yEnd: .value("累计", ticks.last!))
                    .foregroundStyle(colors.accent.opacity(0.09)).cornerRadius(radius).accessibilityHidden(true)
            }
            ForEach(column.parts) { part in
                let halfWidth = report.period == .week ? 0.29 : 0.35
                RectangleMark(xStart: .value("时段", Double(column.id) - halfWidth),
                              xEnd: .value("时段", Double(column.id) + halfWidth),
                              yStart: .value("累计", part.from), yEnd: .value("累计", part.to))
                    .foregroundStyle(part.id.color)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: part.last ? radius : 0,
                                                       topTrailingRadius: part.last ? radius : 0))
                    .opacity((selected == nil || selected == column.id) ? 1 : 0.24)
                    .accessibilityLabel(column.name + "，" + part.id.title)
                    .accessibilityValue(TimeText.length(part.to - part.from))
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: -0.5...(Double(data.count) - 0.5), range: .plotDimension(startPadding: 0, endPadding: 0))
        .chartYScale(domain: 0...ticks.last!)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: ticks) { mark in
                if let y = mark.as(Double.self) {
                    AxisGridLine(stroke: StrokeStyle(lineWidth: differentiate ? 1 : 0.6, dash: y > 0 ? [3, 3] : []))
                        .foregroundStyle(Color.secondary.opacity(0.33))
                    AxisValueLabel(horizontalSpacing: 8) {
                        Text(y == 0 ? "0" : y >= 3600 ? "\(Int(y / 3600))时" : "\(Int(y / 60))分")
                            .font(.caption2.monospacedDigit()).foregroundStyle(colors.quiet)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let plot = proxy.plotFrame {
                    let frame = geometry[plot]
                    ForEach(xMarks, id: \.self) { x in
                        if let offset = proxy.position(forX: x) {
                            let inset: CGFloat = report.period == .day || report.period == .year ? 13 : 6
                            let position = max(inset, min(offset, frame.width - inset))
                            Text(label(Int(x))).font(.caption.weight(Int(x) == selected ? .bold : .regular))
                                .foregroundStyle(Int(x) == selected ? colors.accent : colors.quiet)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .position(x: frame.minX + position, y: frame.maxY + (type.isAccessibilitySize ? 19 : 14))
                        }
                    }
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .chartXSelection(value: $selection)
        .chartGesture { proxy in
            SpatialTapGesture().onEnded { tap in
                guard let value: Double = proxy.value(atX: tap.location.x) else { return }
                selection = selected == Int(value.rounded()) ? nil : value
            }
        }
        .padding(.bottom, type.isAccessibilitySize ? 35 : 22)
        .accessibilityLabel(focus.title + "时长趋势")
        .accessibilityIdentifier("report.chart")
    }
}
