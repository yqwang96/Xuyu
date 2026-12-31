import SwiftUI

/// Common surfaces. Activity colours stay consistent from the menu to the charts.
struct XuyuPalette {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }

    var paper: Color { dark ? Color(white: 0.087) : Color(red: 0.949, green: 0.959, blue: 0.955) }
    var card: Color { dark ? Color(white: 0.133) : .white }
    var inset: Color { dark ? .white.opacity(0.065) : Color(red: 0.955, green: 0.965, blue: 0.961) }
    var accent: Color {
        dark ? Color(red: 0.47, green: 0.83, blue: 0.74) : Color(red: 0.055, green: 0.39, blue: 0.33)
    }
    var button: Color { Color(red: 0.065, green: 0.425, blue: 0.36) }
    var title: Color {
        dark ? Color(red: 0.93, green: 0.96, blue: 0.95) : Color(red: 0.094, green: 0.166, blue: 0.157)
    }
    var quiet: Color {
        dark ? Color(red: 0.68, green: 0.72, blue: 0.71) : Color(red: 0.345, green: 0.395, blue: 0.384)
    }
    var amber: Color { dark ? .orange : Color(red: 0.65, green: 0.335, blue: 0.065) }
    var line: Color { Color.primary.opacity(dark ? 0.12 : 0.085) }
}

/// Keep a single landscape and type scale across all four pages. A banner
/// can grow with its contents, including multiline accessibility labels.
struct XuyuBanner<Content: View>: View {
    var minimumHeight: CGFloat = 106
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let colors = XuyuPalette(scheme)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content()
            .foregroundStyle(colors.title)
            .padding(.horizontal, 20).padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
            .background { MistLandscape().opacity(size.isAccessibilitySize ? 0.38 : 1) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(colors.accent.opacity(0.08)).allowsHitTesting(false) }
    }
}

struct XuyuPageTitle: View {
    let text: String
    @ScaledMetric(relativeTo: .title2) private var fontSize: CGFloat = 23
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: fontSize, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

struct XuyuDateArrow: View {
    let forward: Bool
    let period: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    var body: some View {
        let colors = XuyuPalette(scheme)
        #if os(macOS)
        let width: CGFloat = 26
        #else
        let width: CGFloat = 40
        #endif
        return Button(action: action) {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.subheadline.weight(.semibold)).foregroundStyle(colors.accent.opacity(enabled ? 1 : 0.43))
                .frame(width: width, height: width)
                .background(colors.accent.opacity(hover && enabled ? 0.16 : 0.065), in: Circle())
                #if os(iOS)
                .background(colors.card.opacity(0.85), in: Circle())
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
        .accessibilityLabel((forward ? "下一" : "上一") + period)
    }
}

struct XuyuCard<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder let contents: () -> Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colors = XuyuPalette(scheme)
        contents()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(colors.card, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .shadow(color: Color.black.opacity(colors.dark ? 0.08 : 0.028), radius: 5, y: 2)
    }
}

struct XuyuIconButton: ButtonStyle {
    #if os(macOS)
    var side: CGFloat = 30
    #else
    var side: CGFloat = 42
    #endif
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let colors = XuyuPalette(scheme)
        configuration.label
            .frame(width: side, height: side)
            .foregroundStyle(colors.accent)
            .background(colors.accent.opacity(configuration.isPressed ? 0.26 : (hover ? 0.18 : 0.1)), in: Circle())
            #if os(iOS)
            .background(colors.card.opacity(0.88), in: Circle())
            #endif
            .contentShape(Circle())
            .opacity(enabled ? 1 : 0.42)
            .onHover { hover = $0 }
    }
}

struct XuyuButton: ButtonStyle {
    var primary = false
    var compact = false
    var wideOnPhone = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        let colors = XuyuPalette(scheme)
        #if os(macOS)
        let height: CGFloat = compact ? 30 : 34
        #else
        let height: CGFloat = compact ? 42 : 48
        #endif
        return configuration.label
            .font(.system(compact ? .subheadline : .body, weight: .semibold))
            .foregroundStyle(primary ? .white : colors.accent)
            .padding(.horizontal, compact ? 13 : 18)
            #if os(iOS)
            .frame(maxWidth: wideOnPhone ? .infinity : nil)
            #endif
            .frame(minHeight: height)
            .background(primary ? colors.button : colors.accent.opacity(colors.dark ? 0.135 : 0.085), in: Capsule())
            .overlay {
                Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (hover && enabled ? 0.04 : 0)))
                    .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.45)
            .onHover { hover = $0 }
    }
}

/// Original, scalable ink landscape. Keep a quiet zone at the leading edge
/// for text, including on a narrow phone. The ridges are stationary.
struct MistLandscape: View {
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        let colors = XuyuPalette(scheme)
        let sky = night ? Color(red: 0.105, green: 0.185, blue: 0.182)
                        : Color(red: 0.868, green: 0.925, blue: 0.90)
        let mist = night ? Color(red: 0.165, green: 0.236, blue: 0.24)
                         : Color(red: 0.966, green: 0.965, blue: 0.921)
        let ink = night ? Color(red: 0.41, green: 0.675, blue: 0.626)
                        : Color(red: 0.106, green: 0.319, blue: 0.299)
        let sun = night ? Color(red: 0.95, green: 0.918, blue: 0.774)
                        : Color(red: 0.933, green: 0.594, blue: 0.298)
        #if os(iOS)
        let quietEdge: CGFloat = 0.42
        #else
        let quietEdge: CGFloat = 0.29
        #endif
        ZStack {
            LinearGradient(colors: [sky, mist, colors.paper], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                let w = size.width
                let h = size.height
                guard w > 0, h > 0 else { return }
                let center = CGPoint(x: w * (compact ? 0.745 : 0.732), y: h * 0.255)
                let radius = min(h * 0.113, w * 0.034)
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .radialGradient(Gradient(colors: [sun.opacity(0.16), .clear]),
                                                   center: center, startRadius: 0, endRadius: radius * 4.4))
                let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                   width: 2 * radius, height: 2 * radius))
                context.fill(disc, with: .linearGradient(Gradient(colors: [sun, sun.opacity(0.62)]),
                                                       startPoint: CGPoint(x: center.x, y: center.y - radius),
                                                       endPoint: CGPoint(x: center.x, y: center.y + radius)))
                // Interpolate the ridge line, then add a little deterministic
                // texture in point space so it stays fine on Retina screens.
                func ridge(_ heights: [CGFloat], _ opacity: Double, _ bottom: CGFloat, _ phase: CGFloat) {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: h * bottom))
                    let n = heights.count - 1
                    for point in 0...Int(ceil(w)) {
                        let x = CGFloat(point)
                        let t = min(1, x / w) * CGFloat(n)
                        let i = min(n - 1, Int(t))
                        let a = t - CGFloat(i)
                        let ease = a * a * (3 - 2 * a)
                        let level = heights[i] + (heights[i + 1] - heights[i]) * (0.64 * a + 0.36 * ease)
                        let grain = sin(x * 0.135 + phase) * 0.92 + sin(x * 0.37 + 2 * phase) * 0.52
                        let edge = sin(x * 1.47 + phase) * 0.28 + sin(x * 2.4 + phase) * 0.18
                        path.addLine(to: CGPoint(x: x, y: h * level + grain + edge))
                    }
                    path.addLine(to: CGPoint(x: w, y: h * bottom))
                    path.closeSubpath()
                    let gradient = Gradient(colors: [ink.opacity(opacity), ink.opacity(opacity * 0.48), ink.opacity(0.018)])
                    context.fill(path, with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: h * 0.31),
                                                             endPoint: CGPoint(x: 0, y: h * bottom)))
                }
                ridge([0.6,0.62,0.59,0.53,0.52,0.34,0.42,0.31,0.46,0.39,0.52,0.55,0.42,0.48,0.41,0.32,0.37],
                      night ? 0.24 : 0.21, 0.76, 2)
                ridge([0.5,0.6,0.49,0.54,0.44,0.39,0.54,0.49,0.34,0.25,0.405,0.43,0.57,0.63,0.56,0.46,0.50,0.37,0.42],
                      night ? 0.32 : 0.34, 0.85, 5)
                ridge([0.54,0.68,0.53,0.65,0.66,0.55,0.63,0.51,0.52,0.42,0.49,0.58,0.665,0.68,0.77,0.74,0.68,0.56,0.61,0.46,0.34],
                      night ? 0.46 : 0.47, 0.94, 6)
                ridge([0.55,0.64,0.7,0.6,0.72,0.61,0.66,0.78,0.69,0.62,0.69,0.73,0.8,0.85,0.81,0.67,0.63,0.55],
                      night ? 0.46 : 0.63, 1.07, 4)
                for (dx, dy, scale) in [(-3.2, -0.18, 1.0), (-2.35, -0.59, 0.68), (-3.88, -0.74, 0.55)] {
                    let p = CGPoint(x: center.x + dx * radius, y: center.y + dy * radius)
                    let r = radius * scale * 0.34
                    var mark = Path()
                    mark.move(to: CGPoint(x: p.x - r, y: p.y - r * 0.32))
                    mark.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r * 0.28), control: CGPoint(x: p.x - r * 0.42, y: p.y - r * 0.38))
                    mark.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y - r * 0.5), control: CGPoint(x: p.x + r * 0.26, y: p.y - r * 0.42))
                    context.stroke(mark, with: .color(ink.opacity(0.72)), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
                }
            }
            LinearGradient(stops: [.init(color: colors.paper, location: 0),
                                   .init(color: colors.paper.opacity(0.96), location: quietEdge),
                                   .init(color: colors.paper.opacity(0.05), location: 0.71),
                                   .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .allowsHitTesting(false).accessibilityHidden(true).clipped()
    }
}
