import SwiftUI

extension Color {
    static let aqua = Color(nsColor:NSColor(name:nil) { a in
        a.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(srgbRed:0.14,green:0.83,blue:0.73,alpha:1) : NSColor(srgbRed:0.0,green:0.49,blue:0.43,alpha:1)
    })
    static let royal = Color(nsColor:NSColor(name:nil) { a in
        a.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(srgbRed:0.35,green:0.65,blue:1,alpha:1) : NSColor(srgbRed:0.11,green:0.38,blue:0.88,alpha:1)
    })
    static let lilac = Color(nsColor:NSColor(name:nil) { a in
        a.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(srgbRed:0.77,green:0.59,blue:1,alpha:1) : NSColor(srgbRed:0.51,green:0.29,blue:0.83,alpha:1)
    })
    static let line = Color.primary.opacity(0.10)
    static let subtle = Color.secondary.opacity(0.09)
    static let card = Color(nsColor:NSColor(name:nil) { a in
        a.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(white:0.145,alpha:1) : .white
    })
    static let ground = Color(nsColor:NSColor(name:nil) { a in
        a.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(white:0.095,alpha:1) : NSColor(srgbRed:0.946,green:0.958,blue:0.974,alpha:1)
    })
}
extension Destination {
    var color: Color {
        switch self {
        case .gateway: return .royal
        case .home: return .aqua
        case .lab: return .lilac
        case .wan: return .orange
        case .media: return .pink
        }
    }
}
extension Mark.Kind {
    var color: Color {
        switch self {
        case .roam, .wifi: return .lilac
        case .channel: return .orange
        case .disconnect, .gap: return .red
        case .reconnect: return .aqua
        case .phase, .note: return .royal
        case .room: return .secondary
        }
    }
    var icon: String {
        switch self {
        case .channel: return "arrow.left.arrow.right"
        case .roam, .wifi: return "wifi"
        case .disconnect, .gap: return "wifi.slash"
        case .reconnect: return "checkmark"
        case .phase: return "arrow.up.arrow.down"
        case .note: return "flag.fill"
        case .room: return "mappin"
        }
    }
}
extension View {
    func panel(_ padding: CGFloat = 14) -> some View {
        self.padding(padding).background(Color.card,in:RoundedRectangle(cornerRadius:14,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:14,style:.continuous).stroke(Color.primary.opacity(0.07),lineWidth:1))
    }
}
struct Legend: View {
    let name: String
    let color: Color
    var body: some View {
        HStack(spacing:4) {
            Circle().fill(color).frame(width:7,height:7)
            Text(name).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
        }.fixedSize()
    }
}
struct Plot: View {
    let trace: Trace
    let targets: [Destination]
    let names: [String:String]
    var history = false
    var initial: Date? = nil
    @State private var span = 90
    @State private var position: Double = 1
    @State private var cursor: CGFloat?
    @State private var hidden = Set<Destination>()
    var body: some View {
        let last = trace.latest == .distantPast ? Date() : trace.latest
        let first = initial ?? trace.readings.first?.time ?? last
        let total = max(last.timeIntervalSince(first),1)
        let range = span == 0 ? total : Double(span)
        let maxShift = history ? max(0,total-range) : 0
        let end = last.addingTimeInterval(-(1-position)*maxShift)
        let begin = end.addingTimeInterval(-range)
        let readings = trace.readings.filter { $0.time >= begin && $0.time <= end }
        let rounds = trace.rounds.filter { $0.time >= begin && $0.time <= end }
        let marks = trace.marks.filter { $0.time >= begin && $0.time <= end }
        let shown = targets.filter{ !hidden.contains($0) }
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:12) {
                Text(tr("Signal & delay","信号与延迟")).font(.headline)
                Legend(name:tr("AP","接入点"),color:.lilac)
                Legend(name:tr("Channel","信道"),color:.orange)
                Legend(name:tr("Drop / timeout","断开 / 超时"),color:.red)
                Spacer()
                if maxShift > 0 { Slider(value:$position,in:0...1).frame(minWidth:36,maxWidth:85).help(tr("Drag to review an earlier interval","拖动回看其他时段")) }
                Picker("",selection:$span) {
                    Text(tr("30 s","30 秒")).tag(30); Text(tr("90 s","90 秒")).tag(90); Text(tr("5 min","5 分钟")).tag(300)
                    if history { Text(tr("All","全程")).tag(0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:history ? 212 : 165)
            }
            GeometryReader { geo in
                let w = max(10,geo.size.width-52)
                let h = max(90,geo.size.height-24)
                let relative = cursor.map { min(1,max(0,($0-40)/w)) }
                let focus = relative.map { begin.addingTimeInterval($0 * range) }
                Canvas { ctx, _ in
                    drawChart(&ctx,w:w,h:h,readings:readings,rounds:rounds,marks:marks,shown:shown,begin:begin,range:range,focus:focus)
                }
                .contentShape(Rectangle())
                .onContinuousHover { state in
                    switch state { case .active(let point): cursor = point.x; case .ended: cursor = nil }
                }
                if let t = focus {
                    tooltip(t, readings:readings,rounds:rounds,marks:marks,shown:shown,range:range,w:w,relative:relative)
                }
            }.frame(minHeight:165)
            HStack(spacing:14) {
                ForEach(targets) { d in
                    Button {
                        if hidden.contains(d) { hidden.remove(d) } else { hidden.insert(d) }
                    } label: { Legend(name:d.name,color:d.color) }.buttonStyle(.plain).opacity(hidden.contains(d) ? 0.4 : 1).help(tr("Show or hide this latency trace","显示或隐藏这条延迟曲线"))
                }
                Spacer()
                Text(tr("Hover to inspect","悬停查看读数")).font(.caption).foregroundStyle(.secondary)
            }
        }.panel().onAppear { if history { span = 0 } }
    }

    func drawChart(_ ctx:inout GraphicsContext,w:CGFloat,h:CGFloat,readings:[Reading],rounds:[Round],marks:[Mark],shown:[Destination],begin:Date,range:Double,focus:Date?) {
                    let top: CGFloat = 21
                    let mid = h * 0.42
                    let lower = mid + 31
                    let maxRTT = rounds.reduce(0.0) { val, r in max(val,r.pings.compactMap{ shown.contains($0.target) ? $0.result.ms : nil }.max() ?? 0) }
                    let ceiling = [10.0,25,50,100,200,300,500,1000,2000].first(where:{$0>=maxRTT}) ?? 2000
                    func x(_ t: Date) -> CGFloat { CGFloat(40) + CGFloat(t.timeIntervalSince(begin)/range)*w }
                    func sy(_ sig: Int) -> CGFloat { top + min(1,max(0,Double(-sig-30)/60))*(mid-top) }
                    func ly(_ ms: Double) -> CGFloat { h-min(1,ms/ceiling)*(h-lower) }
                    func line(_ a: CGPoint,_ b: CGPoint,_ color: Color,_ dashed: Bool = false) {
                        var path = Path()
                        path.move(to:a); path.addLine(to:b)
                        ctx.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:1,dash:dashed ? [3,3] : []))
                    }
                    func text(_ s: String,_ xx: CGFloat,_ y: CGFloat,_ anchor: UnitPoint = .center,_ color: Color = .secondary) {
                        ctx.draw(Text(s).font(.system(size:10,weight:.medium,design:.monospaced)).foregroundColor(color),at:CGPoint(x:xx,y:y),anchor:anchor)
                    }
                    for i in 0...5 {
                        let px = CGFloat(40) + w*CGFloat(i)/5
                        line(CGPoint(x:px,y:top),CGPoint(x:px,y:h),.subtle)
                        text(wall.string(from:begin.addingTimeInterval(Double(i)*range/5)),px,h+15,i==5 ? .trailing : (i==0 ? .leading : .center))
                    }
                    for sig in [-30,-60,-90] {
                        line(CGPoint(x:40,y:sy(sig)),CGPoint(x:w+40,y:sy(sig)),.line,true)
                        text("\(sig)",32,sy(sig),.trailing)
                    }
                    for tick in [0,ceiling/2,ceiling] {
                        line(CGPoint(x:40,y:ly(tick)),CGPoint(x:w+40,y:ly(tick)),.line,true)
                        text(format(tick,tick.rounded() == tick ? 0 : 1),32,ly(tick),.trailing)
                    }
                    text("dBm",32,7,.trailing,.aqua)
                    text("ms",32,lower-12,.trailing,.royal)
                    if ceiling > 25 {
                        line(CGPoint(x:40,y:ly(20)),CGPoint(x:w+40,y:ly(20)),.orange.opacity(0.45),true)
                    }
                    for m in marks {
                        let px = x(m.time)
                        let color = m.kind.color
                        line(CGPoint(x:px,y:top),CGPoint(x:px,y:h),color.opacity(0.62),true)
                        let y:CGFloat = m.kind == .channel ? 16.0 : 7.0
                        ctx.fill(Path(ellipseIn:CGRect(x:px-3.2,y:y-3.2,width:6.4,height:6.4)),with:.color(color))
                    }
                    func drawSeries(_ data: [(Date,CGFloat?)],color:Color,gap:Double,thick:CGFloat) {
                        var p = Path()
                        var prior: Date?
                        for (t,y) in data {
                            guard let yy = y else { prior = nil; continue }
                            let point = CGPoint(x:x(t),y:yy)
                            if let last = prior, t.timeIntervalSince(last) < gap { p.addLine(to:point) }
                            else {
                                p.move(to:point)
                                ctx.fill(Path(ellipseIn:CGRect(x:point.x-1.8,y:yy-1.8,width:3.6,height:3.6)),with:.color(color))
                            }
                            prior = t
                        }
                        ctx.stroke(p,with:.color(color),style:StrokeStyle(lineWidth:thick,lineCap:.round,lineJoin:.round))
                        if let last = data.last, let y = last.1 {
                            ctx.fill(Path(ellipseIn:CGRect(x:x(last.0)-3,y:y-3,width:6,height:6)),with:.color(color))
                        }
                    }
                    drawSeries(readings.map{($0.time,$0.radio.rssi.map(sy))},color:.aqua,gap:2.4,thick:2.4)
                    for d in shown.reversed() {
                        let samples = rounds.map { r -> (Date,CGFloat?) in
                            let p = r.result(d)
                            if p?.timeout == true {
                                let px = x(r.time)
                                line(CGPoint(x:px-3,y:lower-11),CGPoint(x:px+3,y:lower-5),.red)
                                line(CGPoint(x:px-3,y:lower-5),CGPoint(x:px+3,y:lower-11),.red)
                            }
                            return (r.time,p?.ms.map(ly))
                        }
                        drawSeries(samples,color:d.color.opacity(0.87),gap:2.2,thick:d == .gateway ? 1.65 : 1.35)
                    }
                    if readings.allSatisfy({$0.radio.rssi == nil}) { text(tr("Waiting for signal","等待 Wi-Fi 信号"),40+w/2,(top+mid)/2) }
                    if rounds.isEmpty { text(history ? tr("No probes in this interval","此时段无探测记录") : tr("Start a survey to see latency","开始走测后显示各目标的延迟"),40+w/2,(lower+h)/2) }
                    if let t = focus { line(CGPoint(x:x(t),y:top),CGPoint(x:x(t),y:h),.primary.opacity(0.5)) }

    }
    func tooltip(_ t: Date, readings:[Reading],rounds:[Round],marks:[Mark],shown:[Destination],range:Double,w:CGFloat,relative:CGFloat?) -> some View {
        func distance(_ date:Date) -> Double { abs(date.timeIntervalSince(t)) }
        var lines = [accurate.string(from:t)]
        if let a = readings.min(by:{distance($0.time) < distance($1.time)}), distance(a.time) < 1.6 {
            let x = a.radio
            let db = x.rssi.map(String.init) ?? "—"
            lines.append(x.ap(names) + " · CH " + x.ch + " · " + db + " dBm")
        }
        if let r = rounds.min(by:{distance($0.time) < distance($1.time)}),distance(r.time) < 0.75 {
            lines.append(namedLocation(r.room) + " · " + phaseLabel(r.phase))
            for target in shown {
                guard let value = r.result(target) else { continue }
                let summary = value.ms.map{format($0,2)+" ms"} ?? (value.timeout ? tr("Timeout","超时") : (value.error ?? "—"))
                lines.append(target.name + "   " + summary)
            }
        }
        for event in marks.filter({ distance($0.time) < max(0.35,range*6/Double(w)) }).prefix(3) {
            lines.append(event.label(names))
        }
        let left = (relative ?? 1) > 0.5
        let origin:CGFloat = (cursor ?? 0) + (left ? -224 : 10)
        return Text(lines.joined(separator:"\n"))
            .font(.system(size:11).monospacedDigit()).lineSpacing(3).padding(9)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:9))
            .frame(width:214,alignment:left ? .trailing : .leading)
            .offset(x:origin,y:4).allowsHitTesting(false)
    }
}
