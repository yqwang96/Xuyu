#if DEBUG
import AppKit
import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

/// Test the app's own view and window bounds, without capturing the desktop.
@MainActor enum PanelChecks {
    static func run(_ output: URL) async throws {
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { throw LedgerError.badData }
        try checkBar(button)
        let panel = StatusPanel()
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        defer { panel.hideMenu() }
        try await Task.sleep(nanoseconds:180_000_000)
        guard let screen = NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main else {
            throw LedgerError.badData
        }
        let visible = screen.visibleFrame
        let today = Calendar.current.startOfDay(for:.now)
        let end = today.addingTimeInterval(19*3600+600)
        let sample:[(Int,Int,Activity)] = [
            (0,0,.sleep),(7,0,.life),(7,30,.meal),(7,55,.commute),(8,40,.work),
            (12,0,.meal),(12,35,.exercise),(13,0,.study),(13,30,.work),(16,15,.leisure),
            (16,30,.work),(18,50,.life)]
        var entries = sample.map { h,m,k in
            Entry(.change(k,note:""),at:today.addingTimeInterval(Double(3600*h+60*m)))
        }
        entries.append(Entry(.boundary(.leaveOffice),at:end.addingTimeInterval(-3900),source:.phone))
        entries.append(Entry(.boundary(.enterHome),at:end.addingTimeInterval(-1200),source:.phone))
        let afternoon = today.addingTimeInterval(15 * 3600 + 6 * 60)
        let work = Array(entries.prefix(6)) + [
            Entry(.change(.life, note: ""), at: today.addingTimeInterval(12 * 3600 + 40 * 60)),
            Entry(.change(.work, note: "研发"), at: today.addingTimeInterval(13 * 3600 + 30 * 60), source: .phone)
        ]
        let longNote = String(repeating: "整理会议笔记", count: 20)
        let verbose = [Entry(.change(.work, note: longNote), at: end.addingTimeInterval(-450000), source: .phone)]
        let paused = work + [Entry(.change(.untracked, note: ""), at: afternoon.addingTimeInterval(-600))]
        let cases: [(String, [Entry], Date, NSAppearance.Name)] = [
            ("start", [], end, .aqua), ("focus", work, afternoon, .aqua), ("night", work, afternoon, .darkAqua),
            ("pause", paused, afternoon, .darkAqua), ("full", entries, end, .aqua),
            ("short", entries, end, .aqua), ("narrow", entries, end, .darkAqua), ("verbose", verbose, end, .aqua)
        ]
        for (name, rows, date, appearance) in cases {
            panel.appearance = NSAppearance(named: appearance)
            let model = TimeStore(example: Ledger(rows, now: date))
            MenuBarDisplay.iconAndDuration.apply(to: button, current: model.ledger.current,
                                                 now: date, pending: model.ledger.reviewCount > 0)
            if name == "start" || name == "pause" { model.sampleConnection(enabled: false) }
            var opened: [Int] = []
            var edits = 0
            let menu = StatusMenu(store: model, dashboard: { opened.append($0) }, edit: { _ in edits += 1 }, close: {})
            var bounds = visible
            if name == "short" { bounds.origin.y = visible.maxY-325; bounds.size.height = 325 }
            if name == "narrow" {
                bounds = CGRect(x:visible.minX,y:visible.maxY-387,width:320,height:387)
                model.sampleConnection(warning: DriveExchange.quotaWarning)
                model.message = DriveExchange.quotaWarning
            }
            if name == "verbose" { bounds.size.width = 320 }
            panel.present(menu:menu,button:button,overrideFrame:bounds)
            try await Task.sleep(nanoseconds:460_000_000)
            guard let view = panel.contentView else { throw LedgerError.badData }
            let frame = panel.frame
            let gap = bounds.maxY-frame.maxY
            print("\(name): topGap=\(gap) size=\(frame.size) content=\(panel.naturalHeight) scroll=\(panel.scrollRequired) inside=\(bounds.contains(frame))")
            guard bounds.contains(frame), gap >= 5, panel.naturalHeight > 310, view.bounds.size == frame.size,
                  panel.scrollRequired == (panel.naturalHeight > frame.height) else { throw LedgerError.badData }
            if (name == "short" || name == "narrow") && !panel.scrollRequired { throw LedgerError.badData }
            view.layoutSubtreeIfNeeded()
            try save(view, as: name, in: output)
            if ["focus", "pause", "verbose"].contains(name) {
                try save(button, as: "bar-" + name, in: output)
            }
            if name == "focus" && !panel.scrollRequired {
                try await DesignChecks.panelComparison(menu, size: frame.size, into: output)
            }
            if name == "short" || name == "narrow" {
                guard let scroll = scrollView(in: view), let doc = scroll.documentView else { throw LedgerError.badData }
                let clip = scroll.contentView
                clip.scroll(to: NSPoint(x: 0, y: doc.isFlipped ? doc.bounds.height - clip.bounds.height : 0))
                scroll.reflectScrolledClipView(clip)
                try await Task.sleep(nanoseconds: 240_000_000)
                try save(view, as: name + "-bottom", in: output)
                guard abs(doc.visibleRect.maxY - doc.bounds.maxY) < 1 else { throw LedgerError.badData }
                try await click(panel, x: 80, y: frame.height - 280)
                try await click(panel, x: 80, y: frame.height - 230)
                try await click(panel, x: 45, y: frame.height - 27)
                try await click(panel, x: frame.width - 82, y: frame.height - 27)
                print(name, "reached bottom, pages", opened, "edits", edits)
                guard opened == [2, 0, 3], edits == 1 else { throw LedgerError.badData }
            }
            panel.hideMenu()
        }
        // Exercise live size changes without closing/reopening the pop-up.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("XuyuPanel-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:scratch) }
        let live = TimeStore(isolatedDirectory:scratch)
        let menu = StatusMenu(store:live,dashboard:{_ in},edit:{_ in},close:{})
        panel.present(menu:menu,button:button,overrideFrame:visible)
        try await Task.sleep(nanoseconds:300_000_000)
        let top = panel.frame.maxY, first = panel.naturalHeight
        let now = Date().addingTimeInterval(-0.4)
        // Use full activities, not taps suppressed by the five-minute rule.
        let delta = Double((Ledger.minimumActivityMinutes + 1) * 60)
        if now.timeIntervalSince(today) >= delta * Double(Activity.buttons.count) {
            for (index,activity) in Activity.buttons.enumerated() {
                try live.record(.change(activity,note:""),at:now.addingTimeInterval(-delta * Double(Activity.buttons.count-index)))
            }
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds:400_000_000)
            let second = panel.naturalHeight
            print("activities", live.ledger.day(now).totals.count, "content", first, second, "view", panel.contentView != nil, "top",top,panel.frame.maxY)
            guard second > first, panel.frame.maxY == top, visible.contains(panel.frame) else { throw LedgerError.badData }
            live.message = DriveExchange.quotaWarning
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds:400_000_000)
            let largest = panel.naturalHeight
            print("notice",largest,"top",panel.frame.maxY)
            guard largest > second, panel.frame.maxY == top, visible.contains(panel.frame) else { throw LedgerError.badData }
            live.message = nil
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds:400_000_000)
            print("live: \(first) -> \(second) -> \(largest) -> \(panel.naturalHeight) topStayed=\(top == panel.frame.maxY)")
            guard panel.naturalHeight == second, top == panel.frame.maxY else { throw LedgerError.badData }
        }
        panel.hideMenu()
        try await checkActions(panel, button: button, bounds: visible, directory: scratch.appendingPathComponent("buttons"))
        try await checkStatistics(into: output)
    }

    private static func checkBar(_ button: NSStatusBarButton) throws {
        let suite = "XuyuMenuCheck-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw LedgerError.badData }
        defer { defaults.removePersistentDomain(forName: suite) }
        guard MenuBarDisplay.selected(in: defaults) == .iconAndDuration else { throw LedgerError.badData }
        defaults.set(true, forKey: "smallMenu")
        guard MenuBarDisplay.selected(in: defaults) == .iconAndName else { throw LedgerError.badData }
        defaults.set(true, forKey: "compactIcon")
        guard MenuBarDisplay.selected(in: defaults) == .iconOnly else { throw LedgerError.badData }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = now.addingTimeInterval(-5760)
        for activity in Activity.buttons {
            let current = Ledger([Entry(.change(activity, note: "备注"), at: start)], now: now).current
            for (mode, expected) in [(MenuBarDisplay.iconOnly, ""), (.iconAndName, activity.title),
                                     (.full, activity.title + " 01:36"), (.iconAndDuration, "01:36")] {
                defaults.set(mode.rawValue, forKey: MenuBarDisplay.key)
                let chosen = MenuBarDisplay.selected(in: defaults)
                chosen.apply(to: button, current: current, now: now, pending: false)
                guard chosen == mode, button.image != nil,
                      button.title.trimmingCharacters(in: .whitespaces) == expected else {
                    print("Status title mismatch", activity, chosen, button.title.debugDescription, expected)
                    throw LedgerError.badData
                }
            }
            MenuBarDisplay.iconAndDuration.apply(to: button, current: current, now: now.addingTimeInterval(60), pending: true)
            guard button.title == " 01:37", button.imagePosition == .imageLeading,
                  let help = button.toolTip, !help.contains(activity.title), !help.contains("备注"),
                  help.contains("待核对") else {
                print("Status update mismatch", activity, button.title.debugDescription, button.imagePosition.rawValue, button.toolTip ?? "")
                throw LedgerError.badData
            }
        }
        for entries: [Entry] in [[], [Entry(.change(.untracked, note: ""), at: start)]] {
            let idle = Ledger(entries, now: now).current
            MenuBarDisplay.iconAndDuration.apply(to: button, current: idle, now: now, pending: false)
            guard button.title.isEmpty, button.image != nil, button.imagePosition == .imageOnly else {
                throw LedgerError.badData
            }
        }
        print("Menu bar: legacy preferences, four displays, eight symbols, elapsed time, pending, idle and pause passed.")
    }

    private static func checkActions(_ panel: StatusPanel, button: NSStatusBarButton,
                                     bounds: CGRect, directory: URL) async throws {
        let model = TimeStore(isolatedDirectory: directory)
        let menu = StatusMenu(store: model, dashboard: { _ in }, edit: { _ in }, close: {})
        panel.present(menu: menu, button: button, overrideFrame: bounds)
        defer { panel.hideMenu() }
        try await Task.sleep(nanoseconds: 300_000_000)
        let top = panel.frame.maxY
        // Use the expected on-screen order, independent of the button implementation.
        let order: [Activity] = [.work, .commute, .life, .meal, .study, .exercise, .leisure, .sleep]
        for (index, activity) in order.enumerated() {
            let x = 58 + CGFloat(index % 4) * 80
            let y = 121 + CGFloat(index / 4) * 60
            try await click(panel, x: x, y: y)
            guard model.ledger.current.activity == activity, panel.frame.maxY == top else {
                print("Wrong button at", x, y, model.ledger.current.activity)
                throw LedgerError.badData
            }
        }
        try await click(panel, x: 174, y: 32)
        guard model.ledger.current.activity == .untracked else { throw LedgerError.badData }
        try await click(panel, x: panel.frame.width - 140, y: panel.frame.height - 27)
        guard model.ledger.current.activity == .sleep, panel.frame.maxY == top else { throw LedgerError.badData }
        print("All eight activities, pause and undo passed. Header stayed fixed.")
    }

    private static func save(_ view: NSView, as name: String, in directory: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let cached = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw LedgerError.badData }
        view.cacheDisplay(in: view.bounds, to: cached)
        guard let data = cached.representation(using: .png, properties: [:]) else { throw LedgerError.badData }
        try data.write(to: directory.appendingPathComponent("panel-\(name).png"))
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }

    /// Only the hidden test panel receives events. No system-wide input.
    static func click(_ panel: NSWindow, x: CGFloat, y: CGFloat) async throws {
        guard panel.alphaValue == 0, panel.ignoresMouseEvents, let view = panel.contentView,
              view.bounds.contains(NSPoint(x: x, y: y)) else { throw LedgerError.badData }
        let point = view.convert(NSPoint(x: x, y: y), to: nil)
        guard view.hitTest(point) != nil else { throw LedgerError.badData }
        for kind: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
                event.window === panel, event.locationInWindow == point else { throw LedgerError.badData }
            // Send directly to the target. Posting through the application
            // queue can lose coordinates for nonactivating test windows.
            panel.sendEvent(event)
        }
        try await Task.sleep(nanoseconds: 140_000_000)
    }

    private static func checkStatistics(into directory: URL) async throws {
        let model = TimeStore(example: AnalyticsExample.ledger)
        model.page = 1
        let host = NSHostingController(rootView: Dashboard(store: model))
        let window = NSPanel(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.styleMask = [.borderless, .nonactivatingPanel]
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil); window.close() }
        for (name, width, height) in [("compact", 645, 565), ("wide", 880, 1000)] {
            let sample = NSSize(width: width, height: height)
            window.setContentSize(sample)
            try await Task.sleep(nanoseconds: 380_000_000)
            let view = host.view
            view.layoutSubtreeIfNeeded()
            guard view.bounds.size == sample,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw LedgerError.badData }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw LedgerError.badData }
            try png.write(to: directory.appendingPathComponent("dashboard-mac-" + name + ".png"))
            print("Dashboard", name, view.bounds.size)
        }
    }
}
#endif
