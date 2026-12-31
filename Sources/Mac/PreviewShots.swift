import SwiftUI
#if SWIFT_PACKAGE
import TimeCore
#endif

/// Offline snapshots for regression checks. No launch data is read or saved.
@MainActor
enum PreviewShots {
    static func render(into directory: URL) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let cal = Calendar.current
        let day = cal.date(from:DateComponents(year:2026,month:12,day:24))!
        func at(_ h: Int, _ m: Int = 0) -> Date { day.addingTimeInterval(Double(h * 3600 + m * 60)) }
        func change(_ h:Int,_ m:Int,_ k:Activity,_ note:String = "") -> Entry {
            Entry(.change(k,note:note),at:at(h,m))
        }
        var entries: [Entry] = []
        for i in -3...0 {
            let t = i * 24
            entries += [change(t,0,.sleep),change(t+7,0,.life),change(t+7,55,.commute),
                        change(t+8,40,.work,"产品"),change(t+12,0,.meal),change(t+12,40,.exercise),
                        change(t+13,10,.work,"研发"),change(t+16,15,.life),change(t+16,30,.work,"会议")]
            if i < 0 {
                entries += [change(t+18,5+i*4,.commute),change(t+18,50,.meal),change(t+19,35,.study),change(t+22,0,.life),change(t+23,10,.sleep)]
            }
        }
        entries += [Entry(.boundary(.leaveOffice),at:at(18,5),source:.phone),
                    Entry(.boundary(.enterHome),at:at(18,50),source:.phone),change(18,50,.life)]
        let model = TimeStore(example:Ledger(entries,now:at(19,10)))
        let menu = StatusMenu(store:model,dashboard:{_ in},edit:{_ in},close:{})
        let empty = TimeStore(example:Ledger([],now:at(19,10)))
        try shot(menu.background(Theme.canvas),name:"menu",in:directory)
        try shot(menu.background(Theme.canvas),name:"menu-dark",in:directory,scheme:.dark)
        try shot(StatusMenu(store:empty,dashboard:{_ in},edit:{_ in},close:{}).background(Theme.canvas),name:"empty",in:directory)
        try shot(VStack(spacing:15) { DayPanel(store:model) }.padding(22).frame(width:744).background(XuyuPalette(.light).paper), name:"day",in:directory)
        let example = AnalyticsExample.ledger
        let week = TimeAnalysis(example,period:.week,at:example.now)
        try shot(ReportCards(report:week,focus:.constant(.workAndCommute),readOnly:false,open:{_ in},openDay:{_ in},jump:{})
            .padding(22).frame(width:868).background(XuyuPalette(.light).paper), name:"week",in:directory)
        try shot(VStack(spacing:15) { ReviewPanel(store:model) }.padding(22).frame(width:744).background(XuyuPalette(.light).paper), name:"review",in:directory)
        try shot(VStack(spacing:14) {
            Block { CurrentRow(store:model); CategoryGrid(store:model) }
            SuggestionBlock(store:model,hint:model.ledger.pending[0])
            DayNavigatorSnapshot(store:model)
        }.padding(14).frame(width:375).background(Theme.canvas),name:"compact-layout",in:directory)
    }

    static func shot<V:View>(_ content:V,name:String,in url:URL,scheme:ColorScheme = .light) throws {
        let render = ImageRenderer(content:content.environment(\.colorScheme,scheme)
            .environment(\.locale,Locale(identifier:"zh_CN")).tint(Theme.accent))
        render.scale = 2
        guard let image = render.cgImage,
              let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else { throw LedgerError.badData }
        try png.write(to:url.appendingPathComponent(name + ".png"))
    }
}
private struct DayNavigatorSnapshot: View {
    let store: TimeStore
    var body: some View {
        let report = store.ledger.day(store.ledger.now)
        Block {
            Text("时间分布").font(.headline)
            DayStrip(day:report)
            TotalsGrid(totals:report.totals)
        }
    }
}
