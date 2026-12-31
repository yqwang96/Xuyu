import SwiftUI
import WidgetKit

struct QuickEntry: TimelineEntry { let date: Date }
struct QuickProvider: TimelineProvider {
    func placeholder(in context:Context) -> QuickEntry { QuickEntry(date:.now) }
    func getSnapshot(in context:Context,completion:@escaping (QuickEntry)->Void) { completion(placeholder(in:context)) }
    func getTimeline(in context:Context,completion:@escaping (Timeline<QuickEntry>)->Void) {
        completion(Timeline(entries:[placeholder(in:context)],policy:.never))
    }
}

struct WidgetGrid: View {
    @Environment(\.widgetFamily) private var family
    private let items: [(String,String,String,Color)] = [
        ("work","工作","briefcase.fill",.blue),("commute","通勤","tram.fill",.orange),
        ("life","生活","house.fill",.teal),("meal","用餐","fork.knife",.red),
        ("study","学习","book.fill",.cyan),("exercise","运动","figure.run",.green),
        ("leisure","娱乐","headphones",.pink),("sleep","睡眠","moon.stars.fill",.purple)
    ]
    var body: some View {
        if family == .accessoryCircular {
            Label("通勤",systemImage:"tram.fill").labelStyle(.iconOnly).widgetURL(URL(string:"xuyu://switch/commute"))
        } else {
            let count = family == .systemSmall ? 4 : 8
            Grid(horizontalSpacing:7,verticalSpacing:7) {
                ForEach(0..<2,id:\.self) { row in
                    GridRow {
                        ForEach(0..<(count/2),id:\.self) { col in
                            let (id,label,image,tint) = items[row * (count/2) + col]
                            Link(destination:URL(string:"xuyu://switch/"+id)!) {
                                VStack(spacing:3) {
                                    Image(systemName:image).font(.system(size:17,weight:.medium)).foregroundStyle(tint)
                                    Text(label).font(.system(size:12,weight:.medium))
                                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                                    .background(tint.opacity(0.11),in:RoundedRectangle(cornerRadius:13))
                            }.accessibilityLabel("开始"+label)
                        }
                    }
                }
            }
        }
    }
}

@main
struct XuyuQuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"XuyuQuickWidget",provider:QuickProvider()) { _ in
            WidgetGrid().containerBackground(for:.widget) { Color(uiColor:.systemBackground) }
        }
        .configurationDisplayName("须臾 · 快速切换")
        .description("轻点活动，打开须臾并开始记录。圆形锁屏入口可以记录通勤。")
        .supportedFamilies([.systemSmall,.systemMedium,.accessoryCircular])
    }
}
