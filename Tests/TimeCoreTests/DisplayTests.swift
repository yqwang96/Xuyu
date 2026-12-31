import Foundation
import CoreGraphics
import Testing
@testable import TimeCore

@Test func menuNeverCrossesTheVisibleScreen() {
    let displays = [
        CGRect(x:0,y:70,width:1440,height:844),
        CGRect(x:-1920,y:0,width:1920,height:1054),
        CGRect(x:0,y:930,width:1512,height:930),
        CGRect(x:1700,y:-950,width:1366,height:690),
        CGRect(x:-382,y:0,width:375,height:354),
        CGRect(x:0,y:-700,width:320,height:300)
    ]
    for screen in displays {
        for edge in [screen.minX,screen.midX,screen.maxX-85] {
            for height in [384.25,419,520,830] {
                let button = CGRect(x:edge,y:screen.maxY-1,width:85,height:24)
                let placement = MenuPlacement(visible:screen,button:button,height:height)
                let frame = placement.frame
                #expect(screen.insetBy(dx:5,dy:5).contains(frame))
                #expect(frame.maxY == button.minY-6)
                #expect(placement.needsScroll == (height > frame.height))
                #expect(frame.width <= 358)
            }
        }
    }
}
