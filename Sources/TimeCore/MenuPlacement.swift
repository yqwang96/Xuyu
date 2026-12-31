import Foundation
import CoreGraphics

/// Screen coordinates have an upward Y axis. Never offset relative to the
/// primary display when a user opens the status item on a different display.
public struct MenuPlacement: Equatable, Sendable {
    public let frame: CGRect
    public let needsScroll: Bool
    public static let preferredWidth: CGFloat = 358
    public init(visible: CGRect, button: CGRect, height: CGFloat) {
        let available = visible.insetBy(dx:6,dy:6)
        let width = min(Self.preferredWidth,available.width)
        let top = button.minY >= visible.maxY-70 ? min(available.maxY,button.minY-6) : available.maxY
        let maxHeight = max(1, floor(top-available.minY))
        let actual = min(maxHeight,ceil(height))
        let origin = min(max(available.minX,round(button.midX-width/2)),available.maxX-width)
        frame = CGRect(x:origin,y:top-actual,width:width,height:actual)
        needsScroll = ceil(height) > actual
    }
}
