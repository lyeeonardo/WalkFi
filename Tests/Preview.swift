import SwiftUI
import AppKit

/// Renders synthetic fixtures only. No CoreWLAN access or network tests.
@main @MainActor struct Preview {
    static let output = URL(fileURLWithPath:CommandLine.arguments[1])
    static func render(_ view:some View, _ name:String, _ dimensions:NSSize = NSSize(width:1060,height:695), dark:Bool = false) throws {
        let host = NSHostingView(rootView:view.frame(width:dimensions.width,height:dimensions.height))
        let win = NSWindow(contentRect:NSRect(origin:.zero,size:dimensions),styleMask:[.borderless],backing:.buffered,defer:false)
        win.contentView = host
        win.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin:.zero,size:dimensions)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in:host.bounds)!
        host.cacheDisplay(in:host.bounds,to:rep)
        let prefix = Language.chinese ? "zh-" : "en-"
        try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(prefix+name+".png"))
    }
    static func main() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let suite = "WalkFi-Preview-" + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let store = Archive(folder:output.appendingPathComponent("sample-data"))
        let m = Monitor(store:store,preferences:prefs)
        m.profile.gateway = "10.23.42.1"
        m.profile.server = "10.23.42.9"
        m.testLocalIP = "10.23.42.8"
        m.profile.enabled = [.gateway,.home]
        let t = Date(timeIntervalSince1970:1756054800)
        let ids = (1...5).map { "02:AA:00:00:10:0\($0)" }
        let points = Language.chinese ? ["书房","客厅","餐厅","楼上","阳台"] : ["Studio","Lounge","Dining","Upstairs","Patio"]
        m.names = Dictionary(uniqueKeysWithValues:zip(ids,points))
        m.profile.rooms = points
        var r = Radio(state:.up,iface:"en0",ssid:"Field Lab",bssid:ids[0],channel:44,band:"5",width:80,rssi:-54,noise:-95,rate:1201,rx:0.18,tx:0.09)
        m.room = points[0]
        m.radio = r; m.readTime = Date()
        m.page = 4
        try render(MainPanel(model:m),"welcome")
        let info = RunInfo(start:t,title:tr("Studio to lounge","书房至客厅"),targets:[.gateway,.home],interval:0.34,fixed:false,initialRoom:points[0],wanIP:"",wifiSeconds:0.5)
        m.run = info
        for i in 0...270 {
            let now = t.addingTimeInterval(Double(i)*0.34)
            if i == 142 { r.channel = 149; r.bssid = ids[1] }
            if [0,90,169].contains(i) { m.trace.marks.append(Mark(time:now,kind:.room,text:i==0 ? points[0] : (i==90 ? transit:points[1]))) }
            r.rssi = (i<142 ? -50-i/6 : -53) + Int(2*sin(Double(i)/3))
            if i % 2 == 0 { m.observe(Reading(time:now,radio:r)) }
            var pings:[Ping] = []
            for (j,d) in info.targets.enumerated() {
                var ms = 4 + 1.5 * sin(Double(i)/4.0 + Double(j)) + Double(j)*1.1
                if i < 142 && i%17 < 4 { ms += Double(i%17)*20 }
                if d == .wan { ms += 15 }
                pings.append(Ping(target:d,result:ResultPoint(ms:ms)))
            }
            m.trace.rounds.append(Round(seq:i+1,time:now,sample:Reading(time:now,radio:r),room:i<90 ? points[0] : (i<169 ? transit:points[1]),phase:loads[0],pings:pings))
        }
        m.room = points[1]
        m.sent = 271
        m.page = 0
        try render(MainPanel(model:m),"live")
        m.run = nil
        let saved = Saved(info:info,trace:m.trace,end:m.now)
        m.history = [Archived(info:info,url:output.appendingPathComponent("sample.walk"))]
        m.selected = saved
        m.page = 1
        try render(MainPanel(model:m),"replay")
        var runs = [Saved]()
        for (idx,channel) in [36,44,149,157,161].enumerated() {
            let ap = ids[1]
            var radio = r
            radio.channel = channel
            let plan = BenchPlan(mac:ap,alias:points[1],channel:channel,width:80,iface:"en0")
            let start = t.addingTimeInterval(TimeInterval(idx*65))
            let details = RunInfo(start:start,title:points[1]+" · CH "+String(channel),targets:[.gateway,.home],interval:0.34,fixed:false,initialRoom:points[1],wanIP:"",wifiSeconds:0.5,bench:plan,endpoints:["gateway":m.profile.gateway,"home":m.profile.server])
            let throughput = SpeedResult(down:Transfer(bytes:Int64([432,576,754,391,401][idx])*1000000,seconds:8),
                                         up:Transfer(bytes:Int64([340,437,597,103,332][idx])*1000000,seconds:8),
                                         transport:"iPerf3")
            var record = Trace(speed:throughput)
            for i in 0..<88 {
                let stamp = start.addingTimeInterval(0.34*Double(i))
                let reading = Reading(time:stamp,radio:radio)
                record.readings.append(reading)
                let phase = i<40 ? 0 : (i<64 ? 1 : 2)
                let delay = (phase == 0 ? 3.9 : phase == 1 ? 42.4+Double(idx) : 72.7+Double(idx)*15) + sin(Double(i))
                let ms = delay + (i<40 && channel != 149 && i%11 == 0 ? Double(45+idx*6) : 0)
                let pings = [Ping(target:.gateway,result:ResultPoint(ms:ms)),Ping(target:.home,result:ResultPoint(ms:ms+0.6))]
                record.rounds.append(Round(seq:i+1,time:stamp,sample:reading,room:points[1],phase:loads[phase],pings:pings))
            }
            let s = Saved(info:details,trace:record,end:start.addingTimeInterval(31))
            runs.append(s)
            m.history.insert(Archived(info:s.info,url:output.appendingPathComponent("sample-\(idx).walk")),at:0)
        }
        m.speedRows = runs.reversed().compactMap(SpeedRow.init)
        m.radio.channel = 157
        m.readTime = Date()
        m.speedMac = ids[1]
        m.speedFocus = runs[3].info.id
        m.diagnosticSelection = runs[3].info.id
        m.diagnosticReport = DiagnosticReport(runs[3])
        m.page = 4
        try render(MainPanel(model:m),"diagnose")
        try render(MainPanel(model:m),"diagnose-dark",dark:true)
        for i in 0..<5 {
            var radio = r
            radio.bssid = ids[i]; radio.channel = [44,157,36,52,149][i]
            m.savedAPs[ids[i]] = KnownAP(Reading(time:t.addingTimeInterval(Double(i)*40),radio:radio))
            if i<4 { m.expected[ids[i]] = ExpectedRadio(band:"5",channel:[44,149,36,52][i],width:80) }
        }
        m.page = 5
        try render(MainPanel(model:m),"plan")
        m.page = 3; m.readTime = Date()
        try render(MainPanel(model:m),"speed")
        try render(Preferences(model:m),"setup",NSSize(width:585,height:540))
        m.trace = Trace()
        m.radio = Radio(state:.up,iface:"en0",channel:44,band:"5",width:80,rssi:-52)
        m.profile.enabled = Set(Destination.allCases)
        m.page = 0
        try render(MainPanel(model:m),"empty")
    }
}
