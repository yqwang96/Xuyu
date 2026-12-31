import SwiftUI
import AppKit
#if SWIFT_PACKAGE
import TimeCore
#endif

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value = max(value,nextValue()) }
}

struct PanelSurface: View {
    let menu: StatusMenu
    let measured: (CGFloat)->Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ScrollView(.vertical) {
            menu.background(GeometryReader { geometry in
                Color.clear.preference(key:ContentHeightKey.self,value:geometry.size.height)
            })
        }
        .onPreferenceChange(ContentHeightKey.self) { value in
            if value > 0 { DispatchQueue.main.async { measured(value) } }
        }
        .defaultScrollAnchor(.top)
        .scrollBounceBehavior(.basedOnSize)
        .background(XuyuPalette(scheme).paper)
        .clipShape(RoundedRectangle(cornerRadius:19,style:.continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(XuyuPalette(scheme).line, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }
}

@MainActor
final class StatusPanel: NSPanel {
    private var anchor: CGRect = .zero
    private var usable: CGRect = .zero
    private(set) var naturalHeight: CGFloat = 0
    private(set) var scrollRequired = false
    private var outside: Any?
    private var local: Any?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { hideMenu() }

    init() {
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        title = "须臾 · 快速记录"
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.transient,.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        animationBehavior = .none
    }

    func present(menu: StatusMenu, button:NSStatusBarButton, overrideFrame:CGRect? = nil) {
        guard let win = button.window else { return }
        let frameInWindow = button.convert(button.bounds,to:nil)
        let raw = win.convertToScreen(frameInWindow)
        let pointer = NSEvent.mouseLocation
        let display = NSScreen.screens.first(where:{$0.frame.contains(pointer)}) ?? win.screen ?? NSScreen.main
        guard let display else { return }
        let isHere = display.frame.intersects(raw) && abs(raw.maxY - display.frame.maxY) < 96
        usable = overrideFrame ?? display.visibleFrame
        anchor = isHere ? raw : CGRect(x:pointer.x-1,y:usable.maxY,width:2,height:22)
        let probe = NSHostingView(rootView:menu)
        probe.frame.size.width = MenuPlacement.preferredWidth
        probe.layoutSubtreeIfNeeded()
        let initial = probe.fittingSize.height
        naturalHeight = 0
        resize(height:initial > 100 ? initial : 455)
        let body = PanelSurface(menu:menu) { [weak self] height in
            self?.resize(height:height)
        }
        let host = NSHostingView(rootView:body)
        host.sizingOptions = []
        host.frame = CGRect(origin:.zero,size:frame.size)
        host.autoresizingMask = [.width,.height]
        contentView = host
        if overrideFrame == nil {
            makeKeyAndOrderFront(nil)
            installDismissal()
        } else {
            // A layout test should not capture a click or take keyboard focus.
            orderBack(nil)
        }
    }

    private func resize(height:CGFloat) {
        let padded = ceil(height)+2
        if padded == naturalHeight { return }
        naturalHeight = padded
        let placement = MenuPlacement(visible:usable,button:anchor,height:padded)
        scrollRequired = placement.needsScroll
        setFrame(placement.frame,display:true,animate:false)
        invalidateShadow()
    }
    private func installDismissal() {
        guard outside == nil else { return }
        let eventTypes: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        outside = NSEvent.addGlobalMonitorForEvents(matching:eventTypes) { [weak self] _ in
            Task { @MainActor in self?.hideMenu() }
        }
        local = NSEvent.addLocalMonitorForEvents(matching:eventTypes) { [weak self] event in
            if let self, event.window !== self, event.window?.level == .normal { self.hideMenu() }
            return event
        }
    }
    func hideMenu() {
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        if let local { NSEvent.removeMonitor(local); self.local = nil }
        orderOut(nil)
        contentView = nil
    }
}
