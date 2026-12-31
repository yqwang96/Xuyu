import Foundation
@main enum Benchmark {
 static func main() throws {
    let n=365; let now=Calendar.current.startOfDay(for:Date()).addingTimeInterval(21*3600)
    var local = Archive(); var rows=[Entry]()
    for d in 0..<n {
        let date=now.addingTimeInterval(-Double(d*86400+21*3600))
        func at(_ h:Double)->Date {date.addingTimeInterval(h*3600)}
        let day:[(Double,Activity)] = [(0,.sleep),(7,.life),(7.6,.meal),(7.9,.commute),(8.6,.work),(10,.life),(10.2,.work),(12,.meal),(12.4,.exercise),(12.8,.work),(15,.study),(15.25,.work),(17,.work),(19,.life),(19.3,.meal),(20,.study),(21,.leisure),(22,.life),(23,.sleep)]
        for (h,a) in day { rows.append(Entry(.change(a,note:""),at:at(h))) }
        let a=Entry(.boundary(.leaveOffice),at:at(18.25),source:.phone)
        let b=Entry(.boundary(.enterHome),at:at(19),source:.phone)
        rows.append(contentsOf:[a,b,Entry(.edit([Span(.commute,from:a.timestamp,to:b.timestamp)],suggestion:a.id+"|"+b.id),at:at(19.2))])
    }
    try local.merge(rows,local:true)
    let temp=FileManager.default.temporaryDirectory.appendingPathComponent("XuyuLoad-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:temp) }
    func ms(_ t:Date) -> String {String(format:"%.1f",1000*Date().timeIntervalSince(t))}
    let t=Date();let l=Ledger(local.entries,now:now)
    let k=Date(); let w=l.week(containing:now)
    print(rows.count,"entries, ledger ms",ms(t),"including week ms",ms(k),"work",w.reduce(0){$0+$1[.work]})
    for period in ReportPeriod.allCases {
        let begin = Date()
        let analysis = TimeAnalysis(l,period:period,at:now)
        let commute = analysis.pattern(for:.commute)
        print(period.rawValue,"analysis ms",ms(begin),"days",analysis.recordedDays,"commutes",commute.segments)
    }
    let c=Date();let first=try DriveExchange.run(directory:temp,local:local,now:now,publishToday:true)
    print("initial",first.sent,"packets in ms",ms(c))
    let end=Date();let next=try DriveExchange.run(directory:temp,local:local,now:now,publishToday:true)
    print("unchanged",next.sent,"packets in ms",ms(end),"warnings",next.warnings.count)
 }
}
