import AppKit
import SwiftUI

/// The two wheels share a selection band but never carry into one another.
struct ClockDials: View {
    @Binding var hour: Int
    @Binding var minute: Int
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let colors = XuyuPalette(scheme)
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colors.accent.opacity(colors.dark ? 0.14 : 0.10))
                .frame(height: 39)
            Text(":").font(.system(size: 27, weight: .medium, design: .rounded))
                .foregroundStyle(colors.accent).offset(y: -2).accessibilityHidden(true)
            NativeClockDials(hour: $hour, minute: $minute, palette: colors, reduceMotion: reduceMotion)
        }
        .frame(height: 166)
    }
}

private struct NativeClockDials: NSViewRepresentable {
    @Binding var hour: Int
    @Binding var minute: Int
    let palette: XuyuPalette
    let reduceMotion: Bool

    func makeNSView(context: Context) -> ClockStrip { ClockStrip(frame: .zero) }

    func updateNSView(_ view: ClockStrip, context: Context) {
        view.hours.configure($hour, colors: palette, reduceMotion: reduceMotion)
        view.minutes.configure($minute, colors: palette, reduceMotion: reduceMotion)
    }
}

private final class ClockStrip: NSView {
    let hours = ClockColumn(count: 24)
    let minutes = ClockColumn(count: 60)

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(hours)
        addSubview(minutes)
        hours.neighbor = minutes
        minutes.neighbor = hours
        hours.nextKeyView = minutes
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = bounds.width * 0.5
        hours.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        minutes.frame = NSRect(x: width, y: 0, width: width, height: bounds.height)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self.hours)
        }
    }
}

/// A fractional displacement keeps the numbers under the fingers. The
/// closest row is always the draft value, even during the snap animation.
final class ClockColumn: NSView {
    weak var neighbor: ClockColumn?
    private let count: Int
    private let pitch: CGFloat = 35
    private var binding: Binding<Int>?
    private(set) var index = 0
    private var offset: CGFloat = 0
    private var reduceMotion = false
    private var selectedColor: NSColor = .labelColor
    private var neighborColor: NSColor = .secondaryLabelColor
    private var animation: Timer?
    private var idle: Timer?
    private var downY: CGFloat = 0
    private var lastY: CGFloat = 0
    private var dragTime: TimeInterval = 0
    private var velocity: CGFloat = 0
    private var dragging = false
    private var typed: (digit: Int, time: TimeInterval)?
    private var usingKeys = false

    init(count: Int) {
        self.count = count
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(count == 24 ? "小时" : "分钟")
        setAccessibilityIdentifier(count == 24 ? "edit.wheel.hour" : "edit.wheel.minute")
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(count - 1)
        toolTip = (count == 24 ? "小时" : "分钟") + " · 滚动、上下拖动，或用键盘输入"
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ input: Binding<Int>, colors: XuyuPalette, reduceMotion: Bool) {
        binding = input
        selectedColor = NSColor(colors.accent)
        neighborColor = NSColor(colors.title)
        self.reduceMotion = reduceMotion
        if index != input.wrappedValue {
            stopMotion()
            offset = 0
            typed = nil
            index = input.wrappedValue
        }
        setAccessibilityValue(index)
        needsDisplay = true
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopMotion() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func wrapped(_ value: Int) -> Int { ((value % count) + count) % count }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX + (count == 24 ? 17 : -17), y: bounds.midY)
        let base = Int(offset.rounded())
        for row in (base - 3)...(base + 3) {
            let relative = CGFloat(row) - offset
            let distance = abs(relative)
            guard distance < 2.85 else { continue }
            let weight = max(0, 1 - distance)
            let size = 29 - min(distance, 2.5) * 3.1
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight > 0.5 ? .medium : .regular)
            let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
            let ink = neighborColor.blended(withFraction: weight, of: selectedColor) ?? selectedColor
            let opacity = max(0, 1 - 0.33 * distance - 0.12 * min(1, distance))
            let text = NSAttributedString(string: String(format: "%02d", wrapped(index + row)),
                                          attributes: [.font: rounded, .foregroundColor: ink.withAlphaComponent(opacity)])
            let box = text.size()
            let y = center.y + relative * (pitch - max(0, distance - 1) * 2.5)
            text.draw(at: NSPoint(x: center.x - box.width / 2, y: y - box.height / 2))
        }
        if usingKeys && window?.firstResponder === self {
            let r = NSRect(x: center.x - 31, y: center.y - 17, width: 62, height: 34)
            let ring = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
            selectedColor.withAlphaComponent(0.55).setStroke()
            ring.stroke()
        }
    }

    private func stopMotion() {
        animation?.invalidate()
        animation = nil
        idle?.invalidate()
        idle = nil
    }

    private func select(_ value: Int) {
        let next = wrapped(value)
        guard next != index else { return }
        index = next
        setAccessibilityValue(index)
        binding?.wrappedValue = index
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    /// Apply fractional trackpad or drag input. Only full rows change the binding.
    private func move(_ rows: CGFloat) {
        stopMotion()
        offset += rows
        let change = Int(offset.rounded())
        offset -= CGFloat(change)
        select(index + change)
        needsDisplay = true
    }

    private func settle(steps: Int = 0) {
        stopMotion()
        let start = offset - CGFloat(steps)
        select(index + steps)
        offset = 0
        needsDisplay = true
        guard !reduceMotion, abs(start) > 0.01, window != nil else { return }
        offset = start
        let began = ProcessInfo.processInfo.systemUptime
        let duration = min(0.34, 0.13 + 0.045 * Double(abs(start)))
        let tick = Timer(timeInterval: 1.0 / 90, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / duration)
                self.offset = start * CGFloat(pow(1 - t, 3))
                self.needsDisplay = true
                if t >= 1 { timer.invalidate(); self.animation = nil }
            }
        }
        animation = tick
        RunLoop.main.add(tick, forMode: .common)
    }

    private func beginPointerInput() {
        typed = nil
        usingKeys = false
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.scrollingDeltaY
        guard dy != 0 else { return }
        beginPointerInput()
        if event.hasPreciseScrollingDeltas {
            // Respect native trackpad momentum. Wait for it to stop before
            // centering the selected row, including devices with no phases.
            move(-dy / pitch)
            let timer = Timer(timeInterval: 0.10, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.settle() }
            }
            idle = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            let step = min(3, max(1, Int(abs(dy).rounded())))
            settle(steps: dy < 0 ? step : -step)
        }
    }

    override func mouseDown(with event: NSEvent) {
        beginPointerInput()
        stopMotion()
        downY = convert(event.locationInWindow, from: nil).y
        lastY = downY
        dragging = false
        velocity = 0
        dragTime = event.timestamp
    }

    override func mouseDragged(with event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        guard dragging || abs(y - downY) > 3 else { return }
        dragging = true
        let rows = (lastY - y) / pitch
        let dt = event.timestamp - dragTime
        if dt > 0 { velocity = 0.55 * velocity + 0.45 * rows / CGFloat(dt) }
        lastY = y
        dragTime = event.timestamp
        move(rows)
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            let coast = !reduceMotion && event.timestamp - dragTime < 0.08 ? velocity * 0.085 : 0
            settle(steps: Int(min(5, max(-5, coast)).rounded()))
        } else {
            let displacement = (downY - bounds.midY) / pitch + offset
            settle(steps: Int(displacement.rounded()))
        }
        dragging = false
    }

    override func resignFirstResponder() -> Bool {
        typed = nil
        usingKeys = false
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        usingKeys = true
        needsDisplay = true
        switch event.keyCode {
        case 126, 125: // up / down
            typed = nil
            settle(steps: event.keyCode == 126 ? -1 : 1)
        case 123, 124: // left / right
            if (event.keyCode == 123) == (count == 60) { focusNeighbor() }
        default:
            guard let digit = event.charactersIgnoringModifiers?.first?.wholeNumberValue, digit < 10 else {
                typed = nil
                super.keyDown(with: event)
                return
            }
            let pair = typed.flatMap { event.timestamp - $0.time < 1.25 ? $0.digit * 10 + digit : nil }
            let complete = pair.map { $0 < count } ?? false
            typed = complete || digit * 10 >= count ? nil : (digit, event.timestamp)
            stopMotion()
            offset = 0
            select(complete ? (pair ?? digit) : digit)
            if typed == nil && count == 24 { focusNeighbor() }
        }
    }

    private func focusNeighbor() {
        guard let neighbor else { return }
        window?.makeFirstResponder(neighbor)
        neighbor.usingKeys = true
        neighbor.needsDisplay = true
    }

    override func accessibilityPerformIncrement() -> Bool { settle(steps: 1); return true }
    override func accessibilityPerformDecrement() -> Bool { settle(steps: -1); return true }
}
