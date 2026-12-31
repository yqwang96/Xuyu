import Foundation
import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

extension Activity {
    var color: Color {
        switch self {
        case .work: Color(red:0.21,green:0.49,blue:0.85)
        case .commute: Color(red:0.93,green:0.55,blue:0.16)
        case .life: Color(red:0.13,green:0.63,blue:0.50)
        case .meal: Color(red:0.87,green:0.39,blue:0.36)
        case .exercise: Color(red:0.43,green:0.62,blue:0.20)
        case .study: Color(red:0.15,green:0.59,blue:0.73)
        case .leisure: Color(red:0.82,green:0.36,blue:0.61)
        case .sleep: Color(red:0.53,green:0.45,blue:0.80)
        case .untracked: Color.secondary.opacity(0.48)
        }
    }
}

enum Theme {
    static let accent = Color(red:0.06,green:0.55,blue:0.46)
    static let soft = Color.secondary.opacity(0.085)
    #if os(macOS)
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    #else
    static let canvas = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    #endif
}

struct IconBlock: View {
    let activity: Activity
    var size: CGFloat = 44
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Image(systemName:activity.symbol)
            .font(.system(size:size*0.43,weight:.medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(activity.color)
            .frame(width:size,height:size)
            .background(activity.color.opacity(scheme == .dark ? 0.22 : 0.11),in:RoundedRectangle(cornerRadius:size*0.31))
            .accessibilityHidden(true)
    }
}

struct SmallChip: View {
    var text: String
    var color: Color = Theme.accent
    var body: some View {
        Text(text).font(.system(size:11,weight:.semibold)).lineLimit(1)
            .foregroundStyle(color).padding(.horizontal,8).padding(.vertical,4)
            .background(color.opacity(0.12),in:Capsule())
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct Block<Content:View>: View {
    var padding: CGFloat = 18
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment:.leading,spacing:14) { content() }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(padding)
            .background(Theme.surface,in:RoundedRectangle(cornerRadius:19,style:.continuous))
            .overlay { RoundedRectangle(cornerRadius:19,style:.continuous).strokeBorder(.primary.opacity(0.05)) }
    }
}

/// The same activity order and selection treatment in the menu and timeline.
struct CategoryGrid: View {
    @ObservedObject var store: TimeStore
    var columns = 4
    @Environment(\.colorScheme) private var scheme
    @State private var hovered: Activity?

    var body: some View {
        let colors = XuyuPalette(scheme)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
            ForEach(Activity.buttons) { item in
                let active = store.ledger.current.activity == item
                let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                Button { store.switchTo(item) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: item.symbol).foregroundStyle(item.color)
                            #if os(macOS)
                            .font(.system(size: 17, weight: .medium)).frame(height: 20)
                            #else
                            .font(.system(size: 19, weight: .medium)).frame(height: 23)
                            #endif
                        Text(item.title).foregroundStyle(colors.title)
                            #if os(macOS)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            #else
                            .font(.footnote.weight(active ? .semibold : .medium)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            #endif
                    }
                    #if os(macOS)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    #else
                    .frame(maxWidth: .infinity, minHeight: 64)
                    #endif
                    .background(active ? colors.accent.opacity(colors.dark ? 0.14 : 0.1)
                                       : (hovered == item ? colors.inset : .clear), in: shape)
                    .overlay { if active { shape.strokeBorder(colors.accent.opacity(0.34)) } }
                    .overlay(alignment: .topTrailing) {
                        if active {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(colors.accent).padding(5)
                        }
                    }
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("activity." + item.rawValue)
                .onHover { inside in
                    if inside || hovered == item { hovered = inside ? item : nil }
                }
                .accessibilityLabel((active ? "正在" : "切换到") + item.title)
                .contextMenu {
                    ForEach(item.examples, id: \.self) { detail in
                        Button(detail) { store.switchTo(item, note: detail) }
                    }
                }
                .help("切换到\(item.title)，长按或右键可添加标签")
            }
        }
    }
}

extension Running {
    /// Keep the source and note in the same order in the menu and dashboard.
    var originDescription: String {
        guard let start, activity != .untracked else {
            return self.start == nil ? "选择活动，开始记录" : "选择活动，继续记录"
        }
        var parts = [TimeText.clock(start) + " 开始"]
        if let source, source != .current { parts.append(source.title) }
        if !note.isEmpty { parts.append(note) }
        return parts.joined(separator: " · ")
    }
}

struct CurrentRow: View {
    @ObservedObject var store: TimeStore
    @Environment(\.colorScheme) private var scheme
    private var colors: XuyuPalette { XuyuPalette(scheme) }

    var body: some View {
        let current = store.ledger.current
        let idle = current.activity == .untracked
        let title = idle ? (current.start == nil ? "选择活动" : "已暂停") : current.activity.title
        let detail = current.start == nil ? "轻点下方活动开始记录" : current.originDescription
        #if os(macOS)
        HStack(spacing: 11) {
            IconBlock(activity: current.activity, size: 37)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(detail).foregroundStyle(colors.quiet).lineLimit(1).help(detail)
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .accessibilityIdentifier("timer.origin")
            }
            Spacer(minLength: 5)
            if !idle { counter(current); pause }
        }.foregroundStyle(colors.title)
        #else
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                XuyuPageTitle(title).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                if !idle { counter(current); pause }
            }
            HStack(spacing: 6) {
                Image(systemName: "clock").foregroundStyle(colors.accent).accessibilityHidden(true)
                Text(detail).foregroundStyle(colors.quiet).monospacedDigit().lineLimit(2)
                    .accessibilityIdentifier("timer.origin")
            }.font(.subheadline)
        }
        #endif
    }

    private func counter(_ current: Running) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = current.elapsed(at: store.isExample ? store.ledger.now : context.date)
            Text(TimeText.stopwatch(elapsed, precise: true))
                .font(.system(size: 25, weight: .medium, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                .accessibilityIdentifier("timer.elapsed")
        }
    }
    private var pause: some View {
        Button { store.switchTo(.untracked) } label: {
            Image(systemName: "pause.fill").font(.system(size: 13, weight: .medium))
        }
        .buttonStyle(XuyuIconButton()).help("暂停记录").accessibilityLabel("暂停记录")
        .accessibilityIdentifier("timer.pause")
    }
}

struct DayStrip: View {
    let day: DayReport
    var height: CGFloat = 18
    var marks: Bool = true
    var body: some View {
        VStack(spacing:5) {
            GeometryReader { view in
                ZStack(alignment:.leading) {
                    Rectangle().fill(Theme.soft)
                    ForEach(day.spans) { part in
                        let ratio = view.size.width/day.range.duration
                        Rectangle()
                            .fill(part.activity.color)
                            .frame(width:max(0,ratio * part.duration))
                            .offset(x:ratio * part.start.timeIntervalSince(day.range.start))
                            .help("\(TimeText.clock(part.start)) – \(day.endLabel(part))  \(part.activity.title)")
                    }
                }.clipShape(RoundedRectangle(cornerRadius:5,style:.continuous))
            }.frame(height:height)
            if marks {
                HStack(spacing:0) {
                    ForEach([0,6,12,18,24],id:\.self) { h in
                        if h != 0 { Spacer() }
                        Text(String(format:"%02d",h))
                    }
                }.font(.system(size:10,weight:.medium,design:.rounded)).monospacedDigit().foregroundStyle(.secondary)
            }
        }.accessibilityElement(children:.ignore)
         .accessibilityLabel("全天时间轴，已记录 " + TimeText.length(day.recorded))
    }
}

struct TotalsGrid: View {
    let totals: [Activity:TimeInterval]
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let kinds = Activity.allCases.filter { $0 == .work || $0 == .commute || totals[$0,default:0] > 0 }
        let columns = !compact && size >= .xxLarge ? 1 : 2
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:22),count:columns),spacing:11) {
            ForEach(kinds) { item in
                HStack(spacing:6) {
                    Circle().fill(item.color).frame(width:8,height:8)
                    Text(item.title).foregroundStyle(XuyuPalette(scheme).quiet)
                    Spacer(minLength:2)
                    Text(TimeText.length(totals[item,default:0],compact:compact))
                        .fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                }.font(compact ? .system(size: 12) : .subheadline)
            }
        }
    }
}

struct SuggestionBlock: View {
    @ObservedObject var store: TimeStore
    let hint: Journey
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    private var colors: XuyuPalette { XuyuPalette(scheme) }
    private var arrival: String {
        let sameDay = store.ledger.calendar.isDate(hint.start, inSameDayAs: hint.end)
        return (sameDay ? "" : "次日 ") + TimeText.clock(hint.end)
    }
    private var original: some View {
        HStack(spacing: 5) {
            Circle().fill(hint.original.color).frame(width: 7, height: 7)
            Text("原记录为" + hint.original.title)
        }.font(.subheadline).foregroundStyle(colors.quiet).fixedSize(horizontal: true, vertical: false)
    }

    var body: some View {
        let impact = EditWindow(start: hint.start, end: hint.end)
            .shortActivityImpact(in: store.ledger, activity: .commute, journey: hint, after: hint.afterArrival)
        let folded = impact?.merges.first
        let confirm = hint.afterArrival.map { "确认并转" + $0.title } ?? "确认合并"
        let title = impact == nil ? hint.confirmTitle : confirm
        XuyuCard(padding: compact ? 15 : 18) {
            VStack(alignment: .leading, spacing: compact ? 12 : 16) {
                if compact && !size.isAccessibilitySize {
                    #if os(macOS)
                    HStack(spacing: 13) {
                        shortRoute
                        Spacer(minLength: 1)
                        actions(title)
                    }
                    #else
                    shortRoute
                    #endif
                } else {
                    let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                         : AnyLayout(HStackLayout(spacing: 7))
                    layout {
                        HStack(spacing: 7) {
                            Image(systemName: "location.fill").font(.subheadline).foregroundStyle(colors.accent)
                            Text("通勤待确认").font(.headline).foregroundStyle(colors.title)
                        }
                        if !size.isAccessibilitySize { Spacer(minLength: 2) }
                        Text(TimeText.day(hint.start)).font(.subheadline).foregroundStyle(colors.quiet)
                    }
                    itinerary
                }
                if let folded {
                    Label("通勤不足 \(Ledger.minimumActivityMinutes) 分钟，确认后并入「\(folded.into.title)」。", systemImage: "arrow.triangle.merge")
                        .font(.subheadline).foregroundStyle(colors.amber).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review.shortNotice")
                }
                #if os(macOS)
                if !compact || size.isAccessibilitySize {
                    HStack(spacing: 12) {
                        original
                        Spacer(minLength: 4)
                        actions(title)
                    }
                }
                #else
                if !compact || size.isAccessibilitySize { original }
                actions(title)
                #endif
            }
        }
    }

    private var shortRoute: some View {
        HStack(spacing: 11) {
            Image(systemName: "location.fill").font(.body.weight(.medium))
                .foregroundStyle(colors.accent).frame(width: 35, height: 35)
                .background(colors.accent.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(hint.title).font(.headline).foregroundStyle(colors.title)
                    Text("待确认").font(.caption.weight(.medium)).foregroundStyle(colors.accent)
                }
                let prefix = store.ledger.calendar.isDate(hint.start, inSameDayAs: store.ledger.now) ? "" : TimeText.day(hint.start) + "  "
                Text(prefix + TimeText.clock(hint.start) + " – " + arrival + " · 原记录为" + hint.original.title)
                    .font(.caption).monospacedDigit().foregroundStyle(colors.quiet).fixedSize(horizontal: false, vertical: true)
            }
            #if os(iOS)
            Spacer(minLength: 0)
            #endif
            Text(TimeText.length(hint.duration)).font(.subheadline.weight(.semibold))
                .foregroundStyle(colors.accent).monospacedDigit()
        }
    }

    private var itinerary: some View {
        Group {
            if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) {
                    largeStop(hint.from, time: TimeText.clock(hint.start))
                    Label(TimeText.length(hint.duration), systemImage: "arrow.down")
                        .font(.subheadline).monospacedDigit().foregroundStyle(colors.accent)
                    largeStop(hint.from.other, time: arrival)
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                horizontalRoute
            }
        }
        .padding(.vertical, 16).padding(.horizontal, 14)
        .background(colors.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hint.title + "，" + TimeText.clock(hint.start) + " 到 " + arrival + "，" + TimeText.length(hint.duration))
        .accessibilityIdentifier("review.route")
    }

    private func largeStop(_ place: Place, time: String) -> some View {
        let layout = size >= .accessibility3 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                       : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            Text(place.title).font(.subheadline).foregroundStyle(colors.quiet)
            Text(time).font(.headline.monospacedDigit()).foregroundStyle(colors.title)
        }
    }

    private var horizontalRoute: some View {
        HStack(spacing: 10) {
            endpoint(hint.from, time: TimeText.clock(hint.start))
            VStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "tram.fill").foregroundStyle(Activity.commute.color)
                    Text(TimeText.length(hint.duration)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }.font(.subheadline.weight(.medium)).foregroundStyle(colors.title)
                HStack(spacing: 0) {
                    Circle().fill(colors.accent).frame(width: 5, height: 5)
                    Rectangle().fill(colors.accent.opacity(0.35)).frame(height: 1)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(colors.accent)
                }.padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity)
            endpoint(hint.from.other, time: arrival)
        }
    }

    private func endpoint(_ place: Place, time: String) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: place == .home ? "house" : "building.2").foregroundStyle(colors.accent)
                Text(place.title).foregroundStyle(colors.quiet)
            }.font(.subheadline.weight(.medium))
            Text(time).font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(colors.title)
        }
        .frame(minWidth: 65).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func actions(_ title: String) -> some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                      : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button(title) { store.confirm(hint) }
                .buttonStyle(XuyuButton(primary: true, compact: true))
                .accessibilityIdentifier("review.confirm")
            Button("调整时段") { store.editor = EditorRequest(hint) }
                .buttonStyle(XuyuButton(compact: true)).accessibilityIdentifier("review.adjust")
            Button { store.ignore(hint) } label: {
                Text("忽略").font(.subheadline).foregroundStyle(colors.quiet)
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    #else
                    .frame(minWidth: 34, minHeight: 30)
                    #endif
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("review.ignore")
        }
    }
}
