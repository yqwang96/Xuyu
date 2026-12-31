import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

private func relativeDay(_ date: Date, from first: Date, in calendar: Calendar) -> String {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first),
                                        to: calendar.startOfDay(for: date)).day ?? 0
    switch days {
    case 0: return ""
    case 1: return "次日"
    case -1: return "前一天"
    default: return days > 0 ? "\(days) 天后" : "\(-days) 天前"
    }
}

struct TimeEndpoint: View {
    let name: String
    @Binding var value: Date
    let firstDay: Date
    let key: String
    var small = false
    @State private var editing = false
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.calendar) private var calendar
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 29

    var body: some View {
        let colors = XuyuPalette(scheme)
        let clock = TimeText.clock(value, calendar: calendar)
        let day = relativeDay(value, from: firstDay, in: calendar)
        Button { editing = true } label: {
            let layout = small ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 3))
            layout {
                HStack(spacing: 4) {
                    Text(name)
                    if !day.isEmpty { Text(day).fontWeight(.medium).foregroundStyle(colors.accent) }
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }.font(.subheadline).foregroundStyle(colors.quiet)
                if small { Spacer(minLength: 0) }
                Text(clock).font(.system(size: small ? 17 : min(size, 44), weight: .medium, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.75).monospacedDigit().foregroundStyle(colors.title)
            }
            .frame(maxWidth: .infinity, minHeight: small ? 40 : 76)
            .padding(.horizontal, small ? 12 : 6)
            .background(colors.inset, in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(colors.accent.opacity(editing ? 0.68 : (hovered ? 0.26 : 0)), lineWidth: 1)
            }.contentShape(RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain)
            .accessibilityLabel(name + "时间")
            .accessibilityValue(day.isEmpty ? clock : day + " " + clock)
            .accessibilityIdentifier("edit." + key)
            .onHover { hovered = $0 }
            .popover(isPresented: $editing) {
                EndpointPicker(title: name + "时间", value: value, calendar: calendar) { value = $0 }
            }
    }
}

struct EndpointPicker: View {
    let title: String
    let original: Date
    let calendar: Calendar
    let commit: (Date) -> Void
    @State private var selection: ClockSelection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    private var colors: XuyuPalette { XuyuPalette(scheme) }

    init(title: String, value: Date, calendar: Calendar, commit: @escaping (Date) -> Void) {
        self.title = title
        original = value
        self.calendar = calendar
        self.commit = commit
        _selection = State(initialValue: ClockSelection(value, in: calendar))
    }

    var body: some View {
        let result = selection.instant(in: calendar)
        let offset = relativeDay(selection.anchor, from: original, in: calendar)
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Text(title).font(.headline).foregroundStyle(colors.title)
                if !offset.isEmpty {
                    Text(offset).font(.subheadline.weight(.medium)).foregroundStyle(colors.accent)
                        .accessibilityIdentifier("edit.time.dayOffset")
                }
                Spacer(minLength: 0)
                Button("现在") { selection.useTime(of: Date(), in: calendar) }
                    .buttonStyle(.plain).foregroundStyle(colors.accent)
                    .accessibilityHint("使用当前时分，保留所选日期").help("使用当前时分，保留所选日期")
                    .accessibilityIdentifier("edit.time.now")
            }
            #if os(macOS)
            ClockDials(hour: $selection.hour, minute: $selection.minute)
            #else
            // Use a fixed, transition-free day for the native alarm wheels.
            // Only the two clock components are read back into the local day.
            DatePicker(title, selection: wheelTime, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel).labelsHidden()
                .environment(\.locale, Locale(identifier: "zh_CN@hours=h23"))
                .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("edit.time.wheels")
            #endif
            if result == nil {
                Text("所选日期没有这个时刻，请换一个时间。")
                    .font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7),
                                     count: type.isAccessibilitySize ? 2 : 4), spacing: 7) {
                ForEach([-15, -5, 5, 15], id: \.self) { minutes in
                    Button { selection.shift(minutes, in: calendar) } label: {
                        Text((minutes > 0 ? "+" : "−") + String(abs(minutes)) + "分")
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.74)
                            .frame(maxWidth: .infinity, minHeight: stepHeight)
                            .foregroundStyle(colors.accent)
                            .background(colors.accent.opacity(0.075), in: Capsule())
                            .contentShape(Capsule())
                    }.buttonStyle(.plain)
                        .accessibilityLabel((minutes > 0 ? "增加" : "减少") + "\(abs(minutes)) 分钟")
                        .accessibilityIdentifier("edit.shift.\(minutes)").disabled(result == nil)
                }
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("取消") { dismiss() }.buttonStyle(XuyuButton(compact: true)).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("edit.time.cancel")
                Button("完成") {
                    guard let result else { return }
                    commit(result)
                    dismiss()
                }.buttonStyle(XuyuButton(primary: true, compact: true)).keyboardShortcut(.defaultAction)
                    .disabled(result == nil).accessibilityIdentifier("edit.time.done")
            }.padding(.top, 3)
        }.pickerPanel(width: 286, height: 430)
    }

    #if os(macOS)
    private var stepHeight: CGFloat { 30 }
    #else
    private var stepHeight: CGFloat { 44 }
    private var wheelTime: Binding<Date> {
        Binding {
            Date(timeIntervalSinceReferenceDate: Double(selection.hour * 3600 + selection.minute * 60))
        } set: { newValue in
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            selection.useTime(of: newValue, in: utc)
        }
    }
    #endif
}

struct DateChooser: View {
    @State var draft: EditWindow
    let commit: (EditWindow) -> Void
    @State private var part: Part = .all
    @State private var missingTime = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme

    private enum Part: String, CaseIterable {
        case all = "整段", start = "仅开始", end = "仅结束"
        case stopStart = "办事开始", stopEnd = "办事结束"

        var field: WritableKeyPath<EditWindow, Date>? {
            switch self {
            case .all: return nil
            case .start: return \.start
            case .end: return \.end
            case .stopStart: return \.stopStart
            case .stopEnd: return \.stopEnd
            }
        }
    }

    private var day: Binding<Date> {
        Binding { draft[keyPath: part.field ?? \.start] } set: { newDay in
            guard let next = draft.moved(to: newDay, in: calendar, only: part.field) else {
                missingTime = true
                return
            }
            draft = next
            missingTime = false
        }
    }

    private var scope: some View {
        Picker("调整范围", selection: $part) {
            ForEach(Part.allCases.filter { draft.hasStop || ($0 != .stopStart && $0 != .stopEnd) }, id: \.self) {
                Text($0.rawValue).tag($0)
            }
        }.accessibilityIdentifier("edit.date.scope")
    }

    var body: some View {
        let colors = XuyuPalette(scheme)
        VStack(spacing: 12) {
            HStack {
                Text("调整日期").font(.headline)
                Spacer()
                Button("今天") { day.wrappedValue = Date() }.buttonStyle(.plain).foregroundStyle(colors.accent)
                    .accessibilityIdentifier("edit.date.today")
            }
            if draft.hasStop || type >= .xxLarge {
                scope.pickerStyle(.menu)
            } else {
                scope.pickerStyle(.segmented).labelsHidden()
            }
            DatePicker("日期", selection: day, in: ...max(Date(), day.wrappedValue), displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().id(part)
            Text(missingTime ? "这一天没有对应时刻，请换一天或先调整时间。" :
                    (part == .all ? "起止时间一起移动，保留跨天间隔。" : "只调整所选日期，其他时间保持不变。"))
                .font(.caption).foregroundStyle(missingTime ? Color.red : colors.quiet)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(XuyuButton(compact: true)).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("edit.date.cancel")
                Button("完成") { commit(draft); dismiss() }
                    .buttonStyle(XuyuButton(primary: true, compact: true)).keyboardShortcut(.defaultAction)
                    .disabled(missingTime).accessibilityIdentifier("edit.date.done")
            }
        }
        .onChange(of: part) { _, _ in missingTime = false }
        .pickerPanel(width: 330, height: 560)
    }
}

private extension View {
    /// Keep the confirm row reachable in landscape and with larger text.
    func pickerPanel(width: CGFloat, height: CGFloat) -> some View {
        Group {
            #if os(macOS)
            self.padding(18).frame(width: width)
            #else
            ScrollView {
                self.padding(18)
            }.scrollBounceBehavior(.basedOnSize)
                .presentationDetents([.height(height), .large])
            #endif
        }.environment(\.locale, Locale(identifier: "zh_CN"))
    }
}
