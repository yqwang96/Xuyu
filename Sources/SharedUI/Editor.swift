import SwiftUI
#if os(macOS)
import AppKit
#endif
#if SWIFT_PACKAGE
import TimeCore
#endif

struct EntryEditor: View {
    @ObservedObject var store: TimeStore
    let request: EditorRequest
    @State private var window: EditWindow
    @State private var activity: Activity
    @State private var note: String
    // A sync may finish while this sheet is open. Do not silently turn an
    // incoming offline start into a record the person already saw and edited.
    @State private var openedWith: [Entry]
    @State private var error: String?
    @State private var afterArrival: Activity?
    @State private var calendarOpen = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 21
    @FocusState private var writing: Bool
    @State private var shortPhone = false
    private var tight: Bool { shortPhone && request.journey != nil && !type.isAccessibilitySize }
    private var cardInset: CGFloat { tight ? 11 : 16 }

    init(store: TimeStore, request: EditorRequest) {
        self.store = store
        self.request = request
        let span = request.span
        _window = State(initialValue: EditWindow(start: span.start, end: span.end))
        _activity = State(initialValue: span.activity)
        _note = State(initialValue: span.note)
        _openedWith = State(initialValue: store.ledger.entries)
        _afterArrival = State(initialValue: request.journey?.afterArrival)
    }

    private var palette: XuyuPalette { XuyuPalette(scheme) }
    #if os(macOS)
    private var sheetHeight: CGFloat {
        let desired: CGFloat = request.journey == nil ? (activity == .untracked ? 380 : 520) : 613
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        return min(desired, max(320, (screen?.visibleFrame.height ?? 800) - 64))
    }
    #endif
    private var title: String {
        request.journey != nil ? "核对通勤" : (request.original == nil ? "补记时间" : "修改时段")
    }
    private var showDates: Bool { !calendar.isDate(window.start, inSameDayAs: window.end) }
    private var dateTitle: String {
        let year = calendar.component(.year, from: window.start)
        let first = String(year) + "年" + TimeText.day(window.start, calendar: calendar)
        return showDates ? String(year) + "年" + shortDay(window.start) + " – " + shortDay(window.end) : first
    }
    private func shortDay(_ date: Date) -> String {
        let y = calendar.component(.year, from: date)
        let prefix = calendar.component(.year, from: window.start) == y ? "" : "\(y)年"
        return prefix + "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }
    private var cleanNote: String {
        activity == .untracked ? "" : note.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var issue: String? {
        if let problem = window.problem(now: Date(), replacing: request.original) { return problem }
        if cleanNote.count > 120 { return LedgerError.noteLength.localizedDescription }
        return nil
    }
    private var explanation: String {
        if request.original != nil { return "调整起止时间会改变相邻时段的长度，可撤销。" }
        if let next = afterArrival { return "到达后从 \(TimeText.clock(window.end)) 开始记录「\(next.title)」，可整笔撤销。" }
        if request.journey != nil { return "只补记这段通勤，当前计时继续，可撤销。" }
        if activity == .untracked { return "这段时间将标为未记录，当前计时继续，可撤销。" }
        return "保存会替换这段时间的原记录，当前计时继续，可撤销。"
    }

    private func save() {
        guard issue == nil else { return }
        do {
            if let hint = request.journey {
                try store.accept(hint, start: window.start, end: window.end, stop: window.stopInterval,
                                 note: cleanNote, after: afterArrival)
            } else {
                try store.assign(Span(activity, from: window.start, to: window.end, note: cleanNote),
                                 over: request.original, observing: openedWith)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        let impact = issue == nil ? window.shortActivityImpact(in: store.ledger, activity: activity, original: request.original,
                                                               journey: request.journey, after: afterArrival,
                                                               observing: request.journey == nil ? openedWith : nil) : nil
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: tight ? 9 : 13) {
                    heading
                    rangeCard(impact)
                    if request.journey != nil { journeyOptions(impact) }
                    if activity != .untracked { labels }
                }
                .padding(.horizontal, 20).padding(.bottom, 9)
                .background(alignment: .top) {
                    MistLandscape(compact: true)
                        .frame(height: 120)
                        .opacity(type.isAccessibilitySize ? 0.45 : 1)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.68),
                                                      .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            actions(impact)
        }
        .background(palette.paper.ignoresSafeArea())
        .foregroundStyle(palette.title)
        .tint(palette.accent)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .onChange(of: window) { _, _ in error = nil }
        .onChange(of: activity) { _, _ in error = nil }
        .onChange(of: note) { _, _ in error = nil }
        #if os(macOS)
        .frame(width: 458, height: sheetHeight)
        #else
        .presentationDragIndicator(.visible)
        .onGeometryChange(for: Bool.self) { $0.size.height < 700 } action: { compact in
            if !writing { shortPhone = compact }
        }
        #endif
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: tight ? 3 : 6) {
            Text(title).font(.system(size: titleSize, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Button { writing = false; calendarOpen = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(.subheadline)
                    Text(dateTitle).monospacedDigit()
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }.font(.subheadline.weight(.medium)).foregroundStyle(palette.title.opacity(0.79))
                .frame(minHeight: calendarHeight).contentShape(Rectangle())
            }
            .accessibilityIdentifier("edit.date")
            .buttonStyle(.plain).accessibilityHint("调整整段或单独调整起止日期")
            .popover(isPresented: $calendarOpen) {
                DateChooser(draft: window) { window = $0 }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4).padding(.top, tight ? 18 : 22).padding(.bottom, 1)
    }

    private func rangeCard(_ impact: EditWindow.Impact?) -> some View {
        XuyuCard(padding: cardInset) {
            VStack(spacing: tight ? 9 : 13) {
                HStack(spacing: 8) {
                    if let route = request.journey {
                        activityLabel
                        Text(route.title).font(.caption).foregroundStyle(palette.quiet)
                    } else {
                        Menu {
                            Picker("活动", selection: $activity) {
                                ForEach(Activity.allCases) { item in
                                    Label(item.title, systemImage: item.symbol).tag(item)
                                }
                            }.pickerStyle(.inline)
                        } label: {
                            HStack(spacing: 7) {
                                activityLabel
                                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(palette.quiet)
                            }.contentShape(Rectangle())
                        }.menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
                            .accessibilityLabel("活动，" + activity.title).accessibilityIdentifier("edit.activity")
                    }
                    Spacer(minLength: 0)
                    if window.duration > 0 && window.hasValidStop {
                        HStack(spacing: 5) {
                            Image(systemName: "clock").font(.caption)
                            let counted = impact?.credited ?? 0
                            Text(TimeText.length(counted > 0 ? counted : window.duration - window.paused)).monospacedDigit()
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                        .accessibilityElement(children: .combine).accessibilityIdentifier("edit.duration")
                    }
                }
                let times = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 13))
                times {
                    TimeEndpoint(name: "开始", value: $window.start, firstDay: window.start, key: "start")
                    if !type.isAccessibilitySize {
                        Image(systemName: "arrow.right").font(.system(size: 16, weight: .regular))
                            .foregroundStyle(palette.quiet.opacity(0.7)).accessibilityHidden(true)
                    }
                    TimeEndpoint(name: "结束", value: $window.end, firstDay: window.start, key: "end")
                }
                if request.journey == nil { presets }
            }
        }
    }
    private var activityLabel: some View {
        HStack(spacing: 9) {
            Image(systemName: activity.symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(activity.color).frame(width: 30, height: 30)
                .background(activity.color.opacity(0.115), in: RoundedRectangle(cornerRadius: 10))
            Text(activity.title).font(.headline)
        }
    }

    private var presets: some View {
        let count = type >= .xxLarge ? 2 : 4
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: count), spacing: 8) {
            ForEach([15, 30, 60, 120], id: \.self) { minutes in
                let chosen = Int(window.duration) / 60 == minutes
                Button {
                    writing = false
                    window.setMinutes(minutes)
                } label: {
                    Text(minutes < 60 ? "\(minutes) 分钟" : "\(minutes / 60) 小时")
                        .font(.subheadline.weight(chosen ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: tagHeight)
                        .foregroundStyle(chosen ? palette.accent : palette.quiet)
                        .background(chosen ? palette.accent.opacity(0.105) : Color.clear, in: Capsule())
                        .overlay { Capsule(style: .circular).strokeBorder(chosen ? palette.accent.opacity(0.35) : palette.line) }
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("edit.duration.\(minutes)")
                    .help("保持结束时间，向前补记 \(minutes) 分钟")
                    .accessibilityHint("保持结束时间，调整开始时间")
            }
        }
    }

    private var tagHeight: CGFloat {
        #if os(macOS)
        27
        #else
        42
        #endif
    }

    private var calendarHeight: CGFloat {
        #if os(macOS)
        24
        #else
        40
        #endif
    }

    private var labels: some View {
        XuyuCard(padding: cardInset) {
            VStack(alignment: .leading, spacing: tight ? 7 : 10) {
                HStack {
                    Text("标签或备注").font(.headline)
                    Spacer()
                    Text("\(note.count) / 120").monospacedDigit().font(.caption)
                        .foregroundStyle(cleanNote.count > 120 ? Color.red : palette.quiet)
                }
                HStack(spacing: 8) {
                    Image(systemName: "tag").foregroundStyle(palette.quiet).font(.subheadline)
                    TextField("备注", text: $note, prompt: Text("添加备注，或点选标签").foregroundStyle(palette.quiet.opacity(0.9)))
                        .textFieldStyle(.plain).focused($writing)
                        .accessibilityIdentifier("edit.note")
                    if !note.isEmpty {
                        Button { note = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityLabel("清空备注")
                    }
                }
                .padding(.horizontal, 11)
                .frame(minHeight: tagHeight + 9)
                .background(palette.inset, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(writing ? palette.accent.opacity(0.7) : .clear) }
                #if os(macOS)
                TagRows(spacing: 7) { tagButtons }
                #else
                let columns = type >= .accessibility3 ? 1 : (type >= .xxLarge || [2,4].contains(activity.examples.count) ? 2 : 3)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) { tagButtons }
                #endif
            }
        }
    }

    private var tagButtons: some View {
        ForEach(activity.examples, id: \.self) { option in
            let selected = note == option
            Button { note = selected ? "" : option; writing = false } label: {
                Text(option).font(.subheadline.weight(.medium))
                    #if os(macOS)
                    .padding(.horizontal, 11).frame(minHeight: tagHeight)
                    #else
                    .padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: tagHeight)
                    #endif
                    .foregroundStyle(selected ? .white : palette.accent)
                    .background(selected ? palette.button : palette.accent.opacity(0.075), in: Capsule())
                    .contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("edit.tag." + option)
        }
    }

    private func journeyOptions(_ impact: EditWindow.Impact?) -> some View {
        XuyuCard(padding: cardInset) {
            VStack(alignment: .leading, spacing: tight ? 8 : 12) {
                if request.journey?.afterArrival != nil {
                    HStack {
                        Text("到达后").font(.headline)
                        Spacer()
                        Picker("到达后", selection: $afterArrival) {
                            Text("保持原状态").tag(Activity?.none)
                            ForEach(Activity.allCases) { item in Text(item.title).tag(Optional(item)) }
                        }.labelsHidden().fixedSize()
                    }
                    Divider()
                }
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("中途办事").font(.headline)
                        Group {
                            if let folded = impact?.merges.first(where: { $0.activity == .life }) {
                                Text(TimeText.length(window.paused) + "并入「" + folded.into.title + "」")
                            } else {
                                Text(window.hasStop && window.hasValidStop ? "计入生活 " + TimeText.length(window.paused) : "从通勤时长中扣除，计入生活")
                            }
                        }.font(.caption).foregroundStyle(palette.quiet)
                    }
                    Spacer()
                    Toggle("中途办事", isOn: $window.hasStop).labelsHidden().toggleStyle(.switch)
                        .accessibilityIdentifier("edit.stop")
                        .onChange(of: window.hasStop) { _, on in if on && !window.hasValidStop { window.suggestStop() } }
                }
                if window.hasStop {
                    VStack(spacing: 10) {
                        TimeEndpoint(name: "办事开始", value: $window.stopStart, firstDay: window.start, key: "pauseStart", small: true)
                        TimeEndpoint(name: "办事结束", value: $window.stopEnd, firstDay: window.start, key: "pauseEnd", small: true)
                    }
                }
            }
        }
    }

    private func mergeExplanation(_ impact: EditWindow.Impact) -> String {
        let text: String
        if impact.merges.count == 1, let merge = impact.merges.first {
            let name = window.hasStop ? (merge.activity == .life ? "中途办事" : "一段通勤") : merge.activity.title
            text = "\(name)不足 \(Ledger.minimumActivityMinutes) 分钟，将并入「\(merge.into.title)」。"
        } else {
            text = "\(impact.merges.count) 段活动不足 \(Ledger.minimumActivityMinutes) 分钟，将各自并入前一项。"
        }
        if let next = afterArrival { return text + "\(TimeText.clock(window.end)) 起记「\(next.title)」，可撤销。" }
        return text + "保存后可撤销。"
    }

    private func actions(_ impact: EditWindow.Impact?) -> some View {
        VStack(alignment: .leading, spacing: tight ? 9 : 13) {
            let message = issue ?? error
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: message != nil ? "exclamationmark.circle.fill" : (impact == nil ? "info.circle" : "arrow.triangle.merge"))
                Text(message ?? impact.map(mergeExplanation) ?? explanation)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("edit.notice")
            }.foregroundStyle(message != nil ? Color.red : (impact == nil ? palette.quiet : palette.accent)).font(.caption)
            HStack(spacing: 10) {
                #if os(macOS)
                Spacer(minLength: 0)
                #endif
                Button("取消") { dismiss() }
                    .buttonStyle(XuyuButton()).keyboardShortcut(.cancelAction).accessibilityIdentifier("edit.cancel")
                Button("保存", action: save)
                    .buttonStyle(XuyuButton(primary: true, wideOnPhone: true)).keyboardShortcut(.defaultAction)
                    .disabled(issue != nil).accessibilityIdentifier("edit.save")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, tight ? 12 : 17)
        .background(palette.paper)
    }
}

/// Chips keep their intrinsic widths. The long "指导学生" option no longer
/// leaves five oversized grid cells and an orphaned second row.
private struct TagRows: Layout {
    let spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = arrange(subviews, width: bounds.width).points
        for (item, point) in zip(subviews, points) {
            item.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading, proposal: .unspecified)
        }
    }
    private func arrange(_ views: Subviews, width: CGFloat?) -> (points: [CGPoint], size: CGSize) {
        var points = [CGPoint]()
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        for item in views {
            let size = item.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > (width ?? .infinity) {
                x = 0
                y += height + spacing
                height = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            height = max(height, size.height)
        }
        return (points, CGSize(width: width ?? max(0, x - spacing), height: y + height))
    }
}
