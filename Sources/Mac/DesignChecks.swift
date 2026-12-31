#if DEBUG
import AppKit
import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

/// Render only the app's own nonactivating, off-screen views. The in-memory
/// model has no user journal, live GPS, folder bookmark or pairing credentials.
@MainActor enum DesignChecks {
    static func clock(_ directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let cal = Calendar.current
        let initial = cal.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 11, minute: 42))!
        let end = initial.addingTimeInterval(1800)
        let model = TimeStore(example: Ledger([], now: end))
        let request = EditorRequest(Span(.work, from: initial, to: end))
        let calendar = DateChooser(draft: EditWindow(start: initial, end: end)) { _ in }
        try await capture(calendar.background(XuyuPalette(.light).card), "clock-calendar", into: directory)
        for dark in [false, true] {
            let palette = XuyuPalette(dark ? .dark : .light)
            let picker = EndpointPicker(title: "开始时间", value: initial, calendar: cal) { _ in }
                .background(palette.card).clipShape(RoundedRectangle(cornerRadius: 20))
            let sample = HStack(spacing: 24) {
                EntryEditor(store: model, request: request)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                picker
            }.shadow(color: .black.opacity(0.09), radius: 11, y: 6).padding(28)
             .background(dark ? Color(white: 0.075) : Color(red: 0.879, green: 0.915, blue: 0.905))
            try await capture(sample, dark ? "clock-night" : "clock", into: directory, dark: dark)
        }

        // Send input directly to the two AppKit columns. No event is posted
        // to the user's session, and the draft uses a local variable only.
        var saved: Date?
        let editor = EndpointPicker(title: "开始时间", value: initial, calendar: cal) { saved = $0 }
        let host = NSHostingController(rootView: editor.background(XuyuPalette(.light).card)
            .environment(\.locale, Locale(identifier: "zh_CN")).environment(\.colorScheme, .light))
        let panel = NSPanel(contentViewController: host)
        panel.isReleasedWhenClosed = false
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.appearance = NSAppearance(named: .aqua)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        defer { panel.orderOut(nil); panel.close() }
        panel.setContentSize(host.view.fittingSize)
        panel.orderBack(nil)
        try await Task.sleep(nanoseconds: 360_000_000)
        let view = host.view
        view.layoutSubtreeIfNeeded()
        try export(view, size: view.bounds.size, name: "clock-panel", directory: directory)

        func columns(_ root: NSView) -> [ClockColumn] {
            if let wheel = root as? ClockColumn { return [wheel] }
            return root.subviews.flatMap { columns($0) }
        }
        let pair = columns(view).sorted {
            $0.convert(NSPoint.zero, to: view).x < $1.convert(NSPoint.zero, to: view).x
        }
        guard pair.count == 2, pair[0].index == 11, pair[1].index == 42 else { throw LedgerError.badData }
        let hour = pair[0], minute = pair[1]
        func input(_ column: ClockColumn, _ type: NSEvent.EventType, y: CGFloat, at time: Double) throws {
            let point = column.convert(NSPoint(x: column.bounds.midX, y: column.bounds.midY + y), to: nil)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: time,
                                                  windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                                  clickCount: 1, pressure: 1), event.window === panel else { throw LedgerError.badData }
            switch type {
            case .leftMouseDown: column.mouseDown(with: event)
            case .leftMouseDragged: column.mouseDragged(with: event)
            case .leftMouseUp: column.mouseUp(with: event)
            default: throw LedgerError.badData
            }
        }

        func roll(_ column: ClockColumn, _ delta: Int32, pixel: Bool = false) throws {
            guard let raw = CGEvent(scrollWheelEvent2Source: nil, units: pixel ? .pixel : .line, wheelCount: 1,
                                    wheel1: delta, wheel2: 0, wheel3: 0) else { throw LedgerError.badData }
            if pixel { raw.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }
            guard let event = NSEvent(cgEvent: raw) else { throw LedgerError.badData }
            column.scrollWheel(with: event)
        }

        func type(_ digit: String, into column: ClockColumn, at time: Double) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: time,
                                                windowNumber: panel.windowNumber, context: nil, characters: digit,
                                                charactersIgnoringModifiers: digit, isARepeat: false, keyCode: 18)
            else { throw LedgerError.badData }
            column.keyDown(with: event)
        }

        try roll(hour, -1)
        guard hour.index == 12 && minute.index == 42 else { throw LedgerError.badData }
        try roll(minute, -35, pixel: true)
        try await Task.sleep(nanoseconds: 430_000_000)
        print("Mouse and trackpad", hour.index, minute.index)
        guard hour.index == 12, minute.index == 43 else { throw LedgerError.badData }
        try input(hour, .leftMouseDown, y: -35, at: 1)
        try input(hour, .leftMouseUp, y: -35, at: 1.1)
        try input(minute, .leftMouseDown, y: 0, at: 2)
        try input(minute, .leftMouseDragged, y: 70, at: 2.4)
        try input(minute, .leftMouseUp, y: 70, at: 2.7)
        try await Task.sleep(nanoseconds: 400_000_000)
        print("Tap and drag", hour.index, minute.index)
        guard hour.index == 11, minute.index == 41, saved == nil else { throw LedgerError.badData }
        try type("2", into: hour, at: 3)
        try type("3", into: hour, at: 3.1)
        try type("5", into: minute, at: 4)
        try type("9", into: minute, at: 4.1)
        guard hour.index == 23, minute.index == 59 else { throw LedgerError.badData }
        guard minute.accessibilityPerformIncrement(), hour.index == 23, minute.index == 0,
              hour.accessibilityPerformIncrement(), hour.index == 0, minute.index == 0,
              hour.accessibilityPerformDecrement(), hour.index == 23 else { throw LedgerError.badData }
        try await Task.sleep(nanoseconds: 370_000_000)
        print("Keyboard and wrap", hour.index, minute.index)
        try export(view, size: view.bounds.size, name: "clock-wrap", directory: directory)
        guard saved == nil else { throw LedgerError.badData }
        try await PanelChecks.click(panel, x: view.bounds.width - 47, y: view.bounds.height - 33)
        guard let saved, cal.isDate(initial, inSameDayAs: saved),
              TimeText.clock(saved, calendar: cal) == "23:00" else { throw LedgerError.badData }
        print("Done committed only the clock time")
        panel.orderOut(nil)
        try await checkClockPresentation(directory, excluding: panel)
    }

    /// Exercise the actual sheet and its popover with a disposable journal.
    private static func checkClockPresentation(_ directory: URL, excluding standalone: NSWindow) async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("XuyuClock-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = TimeStore(isolatedDirectory: scratch)
        let cal = Calendar.current
        let start = cal.date(bySettingHour: 11, minute: 42, second: 0, of: Date().addingTimeInterval(-86400))!
        let end = start.addingTimeInterval(1800)
        let parent = NSPanel(contentViewController: NSHostingController(rootView: Dashboard(store: store)))
        parent.isReleasedWhenClosed = false
        parent.styleMask = [.titled, .nonactivatingPanel]
        parent.appearance = NSAppearance(named: .aqua)
        parent.setContentSize(NSSize(width: 645, height: 565))
        parent.alphaValue = 0
        parent.ignoresMouseEvents = true
        parent.center()
        let hide = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification,
                                                          object: nil, queue: .main) { notice in
            MainActor.assumeIsolated {
                guard let window = notice.object as? NSWindow, window.alphaValue != 0 else { return }
                window.alphaValue = 0
                window.ignoresMouseEvents = true
            }
        }
        defer {
            NotificationCenter.default.removeObserver(hide)
            store.editor = nil
            parent.orderOut(nil)
            parent.close()
        }
        parent.orderBack(nil)
        try await Task.sleep(nanoseconds: 200_000_000)
        store.editor = EditorRequest(Span(.work, from: start, to: end))
        try await Task.sleep(nanoseconds: 600_000_000)
        guard let sheet = parent.attachedSheet, let root = sheet.contentView else { throw LedgerError.badData }
        func tap(_ window: NSWindow, x: CGFloat, y: CGFloat) async throws {
            guard let view = window.contentView else { throw LedgerError.badData }
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            try await PanelChecks.click(window, x: x, y: view.isFlipped ? y : view.bounds.height - y)
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        func wheels(in view: NSView) -> [ClockColumn] {
            if let wheel = view as? ClockColumn { return [wheel] }
            return view.subviews.flatMap { wheels(in: $0) }
        }
        for editingStart in [true, false] {
            try await tap(sheet, x: editingStart ? 119 : 334, y: 188)
            guard let picker = NSApp.windows.first(where: { window in
                window !== standalone && window.isVisible && window.contentView.map { !wheels(in: $0).isEmpty } == true
            }), let view = picker.contentView else {
                print("Missing time popover", NSApp.windows.filter(\.isVisible).map(\.frame.size))
                throw LedgerError.badData
            }
            let dials = wheels(in: view).sorted { $0.convert(NSPoint.zero, to: view).x < $1.convert(NSPoint.zero, to: view).x }
            print("In-sheet dials", dials.map(\.index), "size", view.bounds.size,
                  "hour focused", picker.firstResponder === dials.first)
            guard dials.map(\.index) == (editingStart ? [11,42] : [12,12]),
                  view.bounds.height >= 320, view.bounds.width >= 286 else { throw LedgerError.badData }
            if editingStart {
                try export(view, size: view.bounds.size, name: "clock-live", directory: directory)
            } else {
                // Exercise the actual first responder path, not just numeric setters.
                for digit in ["1", "2", "0", "7"] {
                    guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: picker.windowNumber, context: nil,
                                                     characters: digit, charactersIgnoringModifiers: digit,
                                                     isARepeat: false, keyCode: 18) else { throw LedgerError.badData }
                    picker.sendEvent(key)
                    try await Task.sleep(nanoseconds: 70_000_000)
                }
                print("Keyboard in popover", dials.map(\.index))
                guard dials.map(\.index) == [12, 7] else { throw LedgerError.badData }
            }
            let minute = dials[1]
            let below = minute.convert(NSPoint(x: minute.bounds.midX, y: minute.bounds.midY + 35), to: view)
            try await tap(picker, x: below.x, y: view.isFlipped ? below.y : view.bounds.height - below.y)
            guard minute.index == (editingStart ? 43 : 8) else { throw LedgerError.badData }
            let right = minute.convert(minute.bounds, to: view).maxX
            let center = minute.convert(minute.bounds, to: view).midY
            try await tap(picker, x: right - (editingStart ? 28 : 84),
                          y: (view.isFlipped ? center : view.bounds.height - center) + 156)
            guard !picker.isVisible, store.editor != nil, store.ledger.entries.isEmpty else {
                print("Popover failed to close or unexpectedly saved")
                throw LedgerError.badData
            }
        }
        try export(root, size: root.bounds.size, name: "clock-edited", directory: directory)
        try await tap(sheet, x: 402, y: root.bounds.height - 35)
        let spans = store.ledger.intervals(from: start, to: end).filter { $0.activity == .work }
        guard parent.attachedSheet == nil, spans.count == 1,
              spans.first?.start == start.addingTimeInterval(60), spans.first?.end == end else {
            print("Save mismatch", spans.count)
            throw LedgerError.badData
        }
        print("Start Done and End Cancel saved exactly 11:43 to 12:12")
    }

    /// Exercise actual hit areas and mutations using only the test panel and
    /// a fresh journal. No system-wide events, iCloud, GPS or user records.
    static func interactions(_ directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("XuyuPages-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .aqua)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        defer { panel.orderOut(nil); panel.close() }
        let size = NSSize(width: 744, height: 707)
        func show(_ model: TimeStore) async throws {
            panel.contentViewController = NSHostingController(rootView: Dashboard(store: model))
            panel.setContentSize(size)
            panel.orderBack(nil)
            try await Task.sleep(nanoseconds: 440_000_000)
            guard model.isIsolated, panel.contentView?.bounds.size == size else { throw LedgerError.badData }
        }
        func tap(_ x: CGFloat, _ y: CGFloat) async throws {
            panel.contentView?.layoutSubtreeIfNeeded()
            try await PanelChecks.click(panel, x: x, y: y)
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        func save(_ name: String) throws {
            guard let view = panel.contentView else { throw LedgerError.badData }
            try export(view, size: size, name: name, directory: directory)
        }
        let model = TimeStore(isolatedDirectory: scratch)
        try await show(model)
        try await tap(72, 299)
        guard model.ledger.current.activity == .work else { throw LedgerError.badData }
        try await tap(157, 299)
        guard model.ledger.current.activity == .commute else { throw LedgerError.badData }
        try await tap(690, 230)
        guard model.ledger.current.activity == .untracked else { throw LedgerError.badData }
        try await tap(706, 26)
        guard model.ledger.current.activity == .commute else { throw LedgerError.badData }
        print("Time switching, pause and undo OK")
        let dates = TimeStore.pageExample("timeline")
        try await show(dates)
        try await tap(55, 145)
        guard !dates.isToday else { throw LedgerError.badData }
        try await tap(207, 145)
        guard dates.isToday else { throw LedgerError.badData }
        print("Previous and next date OK")
        let stats = TimeStore(example: AnalyticsExample.ledger)
        stats.page = 1
        try await show(stats)
        try await tap(139, 345)
        try save("week-selected")
        try await tap(128, 550)
        print("Selection", stats.page, TimeText.day(stats.selectedDay))
        guard stats.page == 0, stats.ledger.calendar.component(.day, from: stats.selectedDay) == 23 else {
            throw LedgerError.badData
        }
        let review = TimeStore(isolatedDirectory: scratch.appendingPathComponent("review"))
        let now = Date().startOfMinute
        try review.record(.change(.work, note: ""), at: now.addingTimeInterval(-7200))
        try review.mark(.leaveOffice, at: now.addingTimeInterval(-3600))
        try review.mark(.enterHome, at: now.addingTimeInterval(-900))
        review.page = 2
        try await show(review)
        guard let hint = review.ledger.pending.first, hint.duration == 2700 else { throw LedgerError.badData }
        try await tap(693, 351)
        guard review.ledger.pending.isEmpty, review.ledger.current.activity == .work else { throw LedgerError.badData }
        try await tap(706, 26)
        guard review.ledger.pending.first == hint else { throw LedgerError.badData }
        try await tap(537, 351)
        let spans = review.ledger.intervals(from: hint.start, to: hint.end)
        guard review.ledger.pending.isEmpty, review.ledger.current.activity == .life,
              spans.count == 1, spans.first?.duration == 2700, spans.first?.activity == .commute else {
            throw LedgerError.badData
        }
        print("Ignore, undo, confirm, 45 minutes commute, arrival OK")
    }

    static func pages(_ directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let timeline = TimeStore.pageExample("timeline")
        let review = TimeStore.pageExample("review")
        let analytics = TimeStore(example: AnalyticsExample.ledger)
        analytics.page = 1
        guard review.ledger.reviewCount == 1, timeline.ledger.reviewCount == 0 else { throw LedgerError.badData }
        let regular = NSSize(width: 744, height: 707)
        for (name, model) in [("day", timeline), ("week", analytics), ("review", review)] {
            try await capture(Dashboard(store: model), name, into: directory, size: regular)
            try await capture(Dashboard(store: model), name + "-night", into: directory, size: regular, dark: true)
            try await capture(Dashboard(store: model), name + "-small", into: directory, size: NSSize(width: 645, height: 565))
            try await capture(Dashboard(store: model), name + "-tall", into: directory, size: NSSize(width: 884, height: 990))
        }
        let trio = HStack(alignment: .top, spacing: 26) {
            ForEach([timeline, analytics, review], id: \.page) { model in
                Dashboard(store: model).frame(width: regular.width, height: regular.height)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 15, y: 6)
            }
        }.padding(32).background(LinearGradient(colors: [Color(red: 0.922, green: 0.946, blue: 0.936),
                                                       Color(red: 0.808, green: 0.874, blue: 0.854)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
        try await capture(trio, "pages", into: directory)
        let empty = TimeStore.pageExample("blank")
        for (index, name) in ["day-empty", "week-empty", "review-first"].enumerated() {
            empty.page = index
            try await capture(Dashboard(store: empty), name, into: directory, size: regular)
        }
        try await capture(Dashboard(store: TimeStore.pageExample("reviewEmpty")), "review-done", into: directory, size: regular)
        review.page = 0
        try await capture(Dashboard(store: review), "day-trip", into: directory, size: regular)
    }

    static func run(_ directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let calendar = Calendar.current
        let day = min(calendar.date(from: DateComponents(year: 2026, month: 12, day: 29))!,
                      calendar.startOfDay(for: .now.addingTimeInterval(-8 * 3600 - 40 * 60)))
        func at(_ hour: Int, _ minute: Int) -> Date { day.addingTimeInterval(Double(hour * 3600 + minute * 60)) }
        let model = TimeStore(example: Ledger([], now: at(8, 40)))
        let linked = TimeStore(example: Ledger(TimeStore.handoffExample(day: day), now: at(25, 0)))
        linked.selectedDay = day
        let chain = VStack(spacing: 15) { DayPanel(store: linked, showHandoffs: true) }
            .frame(width: 700).padding(22)
        try await capture(chain.background(XuyuPalette(.light).paper), "handoff", into: directory)
        try await capture(chain.background(XuyuPalette(.dark).paper), "handoff-night", into: directory, dark: true)
        func editor(_ request: EditorRequest) -> EntryEditor { EntryEditor(store: model, request: request) }
        let standard = EditorRequest(Span(.work, from: at(8, 10), to: at(8, 40)))
        try await capture(editor(standard), "entry", into: directory)
        let brief = TimeStore(example: Ledger([Entry(.change(.work, note: "研发"), at: at(7, 40))], now: at(8, 40)))
        let draft = EditorRequest(Span(.commute, from: at(8, 37), to: at(8, 40)))
        try await capture(EntryEditor(store: brief, request: draft), "entry-short", into: directory)
        try await capture(editor(EditorRequest(Span(.work, from: at(8, 10), to: at(8, 40), note: "研发"))),
                          "entry-night", into: directory, dark: true)
        try await capture(editor(EditorRequest(Span(.sleep, from: at(-1, 20), to: at(7, 0)), replacing: true)),
                          "entry-overnight", into: directory)
        let trip = Ledger([Entry(.change(.life, note: ""), at: at(7, 15)),
                           Entry(.boundary(.leaveHome), at: at(7, 50), source: .phone),
                           Entry(.boundary(.enterOffice), at: at(8, 35), source: .phone)], now: at(8, 40))
        guard let hint = trip.pending.first else { throw LedgerError.badData }
        try await capture(editor(EditorRequest(hint)), "entry-trip", into: directory)
        model.page = 3
        model.sampleConnection(warning: "iCloud 尚未上传 · 未能访问你的 iCloud 账户。iCloud 服务器可能无法连接或你的设置不正确。", check: at(-1, 58))
        try await capture(Dashboard(store: model), "devices", into: directory, size: NSSize(width: 744, height: 707))
        try await capture(Dashboard(store: model), "devices-tall", into: directory, size: NSSize(width: 744, height: 916))
        try await capture(Dashboard(store: model), "devices-small", into: directory, size: NSSize(width: 645, height: 565))
        try await checkSheet(model, request: standard, directory: directory)
        // Side-by-side at the same scale, using the app views and fixture only.
        let overview = HStack(spacing: 32) {
            editor(standard)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.095), radius: 16, y: 8)
            Dashboard(store: model).frame(width: 744, height: 707)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.095), radius: 16, y: 8)
        }
        .padding(34)
        .background(LinearGradient(colors: [Color(red: 0.92, green: 0.94, blue: 0.93),
                                            Color(red: 0.84, green: 0.89, blue: 0.875)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        try await capture(overview, "edition", into: directory)
        model.sampleConnection(check: at(-1, 58))
        try await capture(Dashboard(store: model), "devices-night", into: directory, size: NSSize(width: 744, height: 707), dark: true)
        model.sampleConnection(enabled: false)
        try await capture(Dashboard(store: model), "devices-local", into: directory, size: NSSize(width: 744, height: 707))
    }

    static func panelComparison(_ menu: StatusMenu, size: CGSize, into directory: URL) async throws {
        let comparison = HStack(spacing: 26) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                PanelSurface(menu: menu, measured: { _ in })
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, scheme)
                    .shadow(color: .black.opacity(0.13), radius: 13, y: 6)
            }
        }
        .padding(28)
        .background(LinearGradient(colors: [Color(red: 0.93, green: 0.95, blue: 0.94),
                                           Color(red: 0.785, green: 0.85, blue: 0.84)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        try await capture(comparison, "panel-appearance", into: directory)
    }

    private static func capture<V: View>(_ content: V, _ name: String, into directory: URL, size requested: NSSize? = nil, dark: Bool = false) async throws {
        let host = NSHostingController(rootView: content.environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.colorScheme, dark ? .dark : .light))
        let window = NSPanel(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.styleMask = [.borderless, .nonactivatingPanel]
        window.alphaValue = 0
        let size = requested ?? host.view.fittingSize
        window.setContentSize(size)
        window.orderBack(nil)
        defer { window.orderOut(nil); window.close() }
        try await Task.sleep(nanoseconds: 260_000_000)
        let view = host.view
        view.layoutSubtreeIfNeeded()
        try export(view, size: size, name: name, directory: directory)
    }

    private static func export(_ view: NSView, size: NSSize, name: String, directory: URL) throws {
        let compact = name.hasPrefix("clock-")
        guard size == view.bounds.size, size.width > (compact ? 260 : 400), size.height > (compact ? 260 : 400),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2,
                  pixelsHigh: Int(size.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw LedgerError.badData }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw LedgerError.badData }
        try png.write(to: directory.appendingPathComponent(name + ".png"))
        print(name, size)
    }

    /// The system sheet may supply different margins than a standalone preview.
    /// Exercise the actual presenter on the smallest supported dashboard.
    private static func checkSheet(_ store: TimeStore, request: EditorRequest, directory: URL) async throws {
        let panel = NSPanel(contentViewController: NSHostingController(rootView: Dashboard(store: store)))
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .aqua)
        panel.styleMask = [.titled, .nonactivatingPanel]
        panel.setContentSize(NSSize(width: 645, height: 565))
        panel.alphaValue = 0
        let minX = NSScreen.screens.map(\.frame.minX).min() ?? 0
        panel.setFrameOrigin(NSPoint(x: minX - 2400, y: 0))
        panel.orderBack(nil)
        defer { store.editor = nil; panel.orderOut(nil); panel.close() }
        try await Task.sleep(nanoseconds: 200_000_000)
        store.editor = request
        try await Task.sleep(nanoseconds: 550_000_000)
        guard let sheet = panel.attachedSheet, let content = sheet.contentView else {
            print("Missing native sheet")
            throw LedgerError.badData
        }
        content.layoutSubtreeIfNeeded()
        print("Sheet frame", sheet.frame.size)
        guard content.bounds.width >= 458, content.bounds.height >= 400 else { throw LedgerError.badData }
        try export(content, size: content.bounds.size, name: "entry-presented", directory: directory)
        store.editor = nil
        try await Task.sleep(nanoseconds: 400_000_000)
        guard panel.attachedSheet == nil else { throw LedgerError.badData }
    }
}
#endif
