import SwiftUI
import Charts
#if SWIFT_PACKAGE
import TimeCore
#endif

struct StatisticsCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        XuyuCard { content().foregroundStyle(XuyuPalette(scheme).title) }
    }
}

func ratioText(_ fraction: Double?) -> String {
    guard let fraction else { return "—" }
    if fraction > 0 && fraction < 0.005 { return "<1%" }
    if fraction >= 0.995 && fraction < 1 { return ">99%" }
    return "\(Int((fraction * 100).rounded()))%"
}

struct ReportCards: View {
    let report: TimeAnalysis
    @Binding var focus: ReportMetric
    var readOnly: Bool
    var open: (Date) -> Void
    var openDay: (Date) -> Void
    var jump: () -> Void
    @State private var selection: Double?
    private var bucket: TimeBucket? {
        report.bucketIndex(at: selection).map { report.buckets[$0] }
    }
    private var qualifier: String { bucket == nil ? "" : report.scope + " · " }

    var body: some View {
        VStack(spacing: 16) {
            #if os(macOS)
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 16) { trend; rhythm }
                VStack(spacing: 16) { distribution; insights; tags }
            }
            #else
            trend
            distribution
            insights
            rhythm
            tags
            #endif
        }
    }
    private var trend: some View {
        TrendCard(report: report, focus: $focus, open: { date in open(date); jump() }, selection: $selection)
    }
    private var distribution: some View {
        DistributionCard(report: report, selected: bucket, openDay: { date in
            openDay(date)
            if readOnly { jump() }
        }) { item in
            selection = nil
            focus = .category(item)
            jump()
        }.id("distribution")
    }
    private var rhythm: some View {
        RhythmCard(report: report, readOnly: readOnly) { date in
            open(date)
            if readOnly || report.period == .year { jump() }
        }.id("rhythm")
    }
    @ViewBuilder private var insights: some View {
        if report.totals.duration(focus) > 0 && focus != .recorded {
            ActivityInsights(report: report, focus: focus, qualifier: qualifier) { date in
                openDay(date)
                if readOnly { jump() }
            }.id("insights")
        }
    }
    @ViewBuilder private var tags: some View {
        if !report.tags.isEmpty { ReportTags(tags: report.tags, qualifier: qualifier).id("tags") }
    }
}

/// "Average working day" is not the same as dividing a week by seven.
/// Keep each metric next to the count actually used for its denominator.
private struct ActivityInsights: View {
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    let report: TimeAnalysis
    let focus: ReportMetric
    let qualifier: String
    let open: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        StatisticsCard {
            VStack(alignment: .leading, spacing: 16) {
                Text(qualifier + focus.title + "规律").font(.headline)
                let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) :
                    AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout {
                    if case let .category(kind) = focus {
                        let pattern = report.pattern(for: kind)
                        if report.period == .day {
                            number("最长一段", pattern.longest?.duration, "当天")
                        } else {
                            number("日均时长", pattern.perActiveDay, "\(pattern.activeDays) 天")
                        }
                        number("平均每段", pattern.perSegment, "\(pattern.segments) 段")
                    } else {
                        let work = report.pattern(for: .work)
                        let commute = report.pattern(for: .commute)
                        if report.period == .day {
                            number("最长连续工作", work.longest?.duration, "")
                        } else {
                            number("日均工作", work.perActiveDay, "\(work.activeDays) 天")
                        }
                        number("每段通勤", commute.perSegment, "\(commute.segments) 段")
                    }
                }
                if let peak = report.peak(for: focus), report.period != .day, report.recordedDays > 1 {
                    Divider()
                    Button { open(peak.day) } label: {
                        let name = TimeText.day(peak.day, calendar: report.calendar)
                        let value = TimeText.length(peak.duration, compact: true)
                        HStack(spacing: 6) {
                            Text("用时最多").foregroundStyle(colors.quiet)
                            Spacer(minLength: 0)
                            Text(name)
                            Text(value).fontWeight(.medium).monospacedDigit().foregroundStyle(colors.accent)
                            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(colors.accent)
                        }.font(.footnote).frame(minHeight: 28).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("report.peak")
                }
            }
        }
    }

    private func number(_ name: String, _ value: TimeInterval?, _ count: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(count.isEmpty ? name : name + " · " + count).font(.footnote).foregroundStyle(colors.quiet)
            Text(value.map { TimeText.length($0, compact: true) } ?? "—")
                .font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

private struct DistributionCard: View {
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    let report: TimeAnalysis
    let selected: TimeBucket?
    var openDay: (Date) -> Void
    var inspect: (Activity) -> Void
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    private var name: String {
        guard let selected else { return "时间分布" }
        let parts = report.components(selected.id)
        switch report.period {
        case .week, .month: return "\(parts.month!)月\(parts.day!)日分布"
        case .year: return "\(parts.month!)月分布"
        case .day: return report.bucketName(selected)
        }
    }

    var body: some View {
        let totals = selected?.totals ?? report.totals
        let items = totals.ranked
        let interval = selected?.range ?? report.range
        if items.isEmpty {
            StatisticsCard {
                Label(name + " · 暂无记录", systemImage: "clock.badge.questionmark")
                    .foregroundStyle(.secondary).font(.subheadline)
            }
        } else {
            distribution(totals, items, interval)
        }
    }

    private func distribution(_ totals: TimeTotals, _ items: [Activity], _ interval: DateInterval) -> some View {
        StatisticsCard {
            VStack(alignment: .leading, spacing: 17) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { expanded.toggle() }
                } label: {
                    HStack {
                        Text(name).font(.headline)
                        Spacer()
                        HStack(spacing: 4) {
                            Text(expanded ? "收起" : (size.isAccessibilitySize ? "展开" : "全部 \(items.count) 项"))
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                        }.foregroundStyle(colors.accent).font(.subheadline.weight(.medium))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("展开或收起分类明细")
                    .accessibilityIdentifier("report.expand")
                if size < .xxLarge {
                    // Give Charts a square proposal in both layouts. A
                    // flexible width alone can collapse the hole onto its label.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            ring(totals, items).frame(width: 118, height: 118)
                            legend(totals, items).frame(minWidth: 156)
                        }
                        HStack(spacing: 10) {
                            ring(totals, items).frame(width: 98, height: 98)
                            legend(totals, items)
                        }
                    }
                } else {
                    VStack(spacing: 18) {
                        ring(totals, items).frame(width: 176, height: 176)
                        legend(totals, items)
                    }
                }
                if expanded {
                    Divider()
                    ForEach(items) { kind in
                        Button { inspect(kind) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: kind.symbol).frame(width: 22).foregroundStyle(kind.color)
                                Text(kind.title)
                                Spacer(minLength: 0)
                                Text(TimeText.length(totals[kind], compact: true)).fontWeight(.medium)
                                Text(ratioText(totals.fraction(kind))).foregroundStyle(.secondary)
                                    .frame(minWidth: 42, alignment: .trailing)
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                            }.font(.subheadline).monospacedDigit().frame(minHeight: 30).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("查看" + kind.title + "趋势")
                            .accessibilityIdentifier("report.activity." + kind.rawValue)
                    }
                }
                Divider()
                let footer = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
                footer {
                    Text("记录率 ") + Text(ratioText(totals.coverage)).fontWeight(.semibold)
                    if !size.isAccessibilitySize { Spacer() }
                    if let day = report.days.last(where: { $0.id >= interval.start && $0.id < interval.end && $0[.untracked] > 0 }),
                       report.period != .day {
                        Button { openDay(day.id) } label: {
                            HStack(spacing: 4) {
                                Text("未记录 " + TimeText.length(totals[.untracked], compact: true))
                                Image(systemName: "chevron.right").font(.caption2.bold())
                            }
                        }.buttonStyle(.plain).accessibilityHint("查看最近有空白的那一天")
                            .accessibilityIdentifier("report.gaps")
                    } else if totals[.untracked] > 0 {
                        Text("未记录 " + TimeText.length(totals[.untracked], compact: true))
                    } else if interval.end > report.until {
                        Text("截至 " + TimeText.clock(report.until, calendar: report.calendar))
                    } else {
                        Label("已全部记录", systemImage: "checkmark")
                    }
                }.font(.footnote).monospacedDigit().foregroundStyle(colors.quiet)
            }
        }
    }

    private func ring(_ totals: TimeTotals, _ items: [Activity]) -> some View {
        Chart(items) { kind in
            SectorMark(angle: .value(kind.title, totals[kind]), innerRadius: .ratio(0.74), angularInset: items.count == 1 ? 0 : 1.3)
                .foregroundStyle(kind.color).cornerRadius(3)
                .accessibilityLabel(kind.title)
                .accessibilityValue(TimeText.length(totals[kind]) + "，" + ratioText(totals.fraction(kind)))
        }
        .chartLegend(.hidden)
        .overlay {
            VStack(spacing: 2) {
                Text("已记录").font(.caption).foregroundStyle(colors.quiet)
                Text(TimeText.length(totals.recorded, compact: true))
                    .font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
            }.lineLimit(1).minimumScaleFactor(0.56).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, size >= .xxLarge ? 31 : 23)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("共记录 " + TimeText.length(totals.recorded))
    }

    private func legend(_ totals: TimeTotals, _ items: [Activity]) -> some View {
        let shown = items.count > 4 ? Array(items.prefix(3)) : items
        return VStack(spacing: 0) {
            ForEach(shown) { kind in
                Button { inspect(kind) } label: {
                    legendRow(kind.title, kind.color, totals[kind], totals.fraction(kind))
                }.buttonStyle(.plain).accessibilityHint("查看" + kind.title + "趋势")
            }
            if items.count > 4 {
                let rest = items.dropFirst(3).reduce(0) { $0 + totals[$1] }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { expanded.toggle() }
                } label: {
                    legendRow("其他", .secondary.opacity(0.48), rest, rest / totals.recorded)
                }.buttonStyle(.plain).accessibilityHint("展开分类明细")
            }
        }
    }

    private func legendRow(_ name: String, _ color: Color, _ duration: TimeInterval, _ share: Double?) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name).font(.subheadline)
            Spacer(minLength: 1)
            Text(TimeText.length(duration, compact: true)).font(.footnote).foregroundStyle(colors.quiet)
                .lineLimit(1).minimumScaleFactor(0.72)
            Text(ratioText(share)).font(.system(.footnote, design: .rounded, weight: .semibold))
                .frame(minWidth: 33, alignment: .trailing)
        }
        .monospacedDigit().frame(minHeight: 32).contentShape(Rectangle())
    }
}

private struct RhythmCard: View {
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    let report: TimeAnalysis
    let readOnly: Bool
    var open: (Date) -> Void
    @State private var allDays = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StatisticsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(report.period == .year ? "每月记录" : report.period == .day ? "当日时间线" : "每日节奏")
                        .font(.headline)
                    Spacer()
                    if report.period != .day {
                        Text("已记录 \(report.recordedDays) 天").font(.footnote).foregroundStyle(colors.quiet)
                    }
                }
                switch report.period {
                case .year:
                    ForEach(report.buckets) { bucket in monthRow(bucket) }
                case .day:
                    if let day = report.days.first {
                        DayStrip(day: day)
                        if !readOnly {
                            Button { open(day.id) } label: {
                                Label("查看当天明细", systemImage: "list.bullet")
                            }.buttonStyle(.plain).foregroundStyle(colors.accent).font(.subheadline)
                        } else {
                            ForEach(day.spans) { item in
                                HStack {
                                    Circle().fill(item.activity.color).frame(width: 8, height: 8)
                                    Text(item.activity.title)
                                    Spacer()
                                    Text(TimeText.clock(item.start, calendar: report.calendar) + " – " + day.endLabel(item, calendar: report.calendar))
                                        .foregroundStyle(.secondary)
                                }.font(.subheadline).monospacedDigit()
                            }
                        }
                    }
                case .week, .month:
                    let rows = report.period == .week ? report.days : report.days.filter { $0.range.start < report.until }
                    ForEach(allDays ? rows : Array(rows.suffix(7))) { day in dayRow(day) }
                    if rows.count > 7 {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { allDays.toggle() }
                        } label: {
                            Text(allDays ? "只看最近 7 天" : "查看全部 \(rows.count) 天").frame(maxWidth: .infinity, minHeight: 34)
                        }.buttonStyle(.plain).foregroundStyle(colors.accent).font(.subheadline)
                    }
                    Divider()
                    Text("灰色为未记录，留白为未来时段。").font(.caption).foregroundStyle(colors.quiet)
                }
            }
        }
    }

    private func dayRow(_ day: DayReport) -> some View {
        let future = day.range.start >= report.until
        let weekday = report.calendar.component(.weekday, from: day.id)
        let name = report.period == .week ? "周" + ["日", "一", "二", "三", "四", "五", "六"][weekday - 1] :
            "\(report.calendar.component(.day, from: day.id))日"
        return Button { open(day.id) } label: {
            HStack(spacing: 9) {
                Text(name).font(.subheadline).frame(minWidth: 32, alignment: .leading)
                DayStrip(day: day, height: 14, marks: false)
                Text(future ? "—" : TimeText.length(day.recorded, compact: true))
                    .font(.caption.monospacedDigit()).foregroundStyle(colors.quiet).frame(minWidth: 62, alignment: .trailing)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }.frame(minHeight: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(future)
            .accessibilityIdentifier("report.day." + String(report.calendar.component(.day, from: day.id)))
            .accessibilityLabel(TimeText.day(day.id, calendar: report.calendar) + (future ? "，尚未开始" : "，记录" + TimeText.length(day.recorded)))
    }
    private func monthRow(_ bucket: TimeBucket) -> some View {
        Button { open(bucket.id) } label: {
            HStack(spacing: 10) {
                Text(report.bucketName(bucket)).frame(minWidth: 36, alignment: .leading)
                ProgressView(value: bucket.totals.coverage ?? 0).tint(colors.accent)
                Text(bucket.future ? "—" : TimeText.length(bucket.totals.recorded, compact: true))
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 74, alignment: .trailing)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.caption2.bold())
            }.font(.subheadline).frame(minHeight: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(bucket.future)
    }
}

private struct ReportTags: View {
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    let tags: [TagSummary]
    let qualifier: String
    @State private var expanded = false
    var body: some View {
        StatisticsCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(qualifier + "标签用时").font(.headline)
                ForEach(expanded ? tags : Array(tags.prefix(5))) { tag in
                    HStack(spacing: 8) {
                        Circle().fill(tag.id.activity.color).frame(width: 8, height: 8)
                        Text(tag.id.activity.title).foregroundStyle(colors.quiet)
                        Text(tag.id.note).lineLimit(2)
                        Spacer()
                        Text(TimeText.length(tag.duration, compact: true)).monospacedDigit().fontWeight(.medium)
                    }.font(.subheadline)
                }
                if tags.count > 5 {
                    Button(expanded ? "收起" : "查看全部 \(tags.count) 个标签") { expanded.toggle() }
                        .buttonStyle(.plain).font(.subheadline).foregroundStyle(colors.accent)
                }
            }
        }
    }
}

struct StatisticsEmpty: View {
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    let period: ReportPeriod
    let current: Bool
    let preview: Bool
    let start: () -> Void
    let example: () -> Void
    var body: some View {
        StatisticsCard {
            VStack(spacing: 16) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 43, weight: .medium)).symbolRenderingMode(.hierarchical)
                    .foregroundStyle(colors.accent).padding(18)
                    .background(colors.accent.opacity(0.09), in: Circle())
                Text((period == .month ? "这个月" : "这一" + (period == .day ? "天" : period.title)) + "还没有记录").font(.title3.bold())
                Text(preview ? "示例展示 2025 至 2026 年的活动。" : "开始记录后，就能在这里看到工作、通勤和其他活动各花了多少时间。")
                    .font(.subheadline).foregroundStyle(colors.quiet).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 270)
                if !preview {
                    Button(current ? "去记录" : "查看时间线", action: start)
                        .buttonStyle(XuyuButton(primary: true)).padding(.top, 8)
                }
                Button(preview ? "退出示例" : "查看示例统计", action: example)
                    .buttonStyle(.plain).foregroundStyle(colors.accent).font(.subheadline).frame(minHeight: 36)
                    .accessibilityIdentifier("report.preview")
            }.frame(maxWidth: .infinity).padding(.vertical, 34)
        }
    }
}
