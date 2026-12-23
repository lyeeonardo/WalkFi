import Foundation

@main struct DiagnosticChecks {
    static let base = Date(timeIntervalSince1970:1_730_000_000)
    static let mac = "02:AA:00:00:10:01"
    static let ssid = "private-network-not-for-share"
    static let alias = "private-title-not-for-share"
    static let gateway = "10.23.42.1"
    static let server = "10.23.42.9"

    static func sample(speed:Bool = true) -> Saved {
        let plan = BenchPlan(mac:mac,alias:alias,channel:44,width:80,iface:"en0",band:"5",port:5201)
        let info = RunInfo(start:base,title:alias,targets:[.gateway,.home],interval:0.34,fixed:!speed,
                           initialRoom:alias,wanIP:"",wifiSeconds:0.5,bench:speed ? plan : nil,
                           endpoints:["gateway":gateway,"home":server])
        var t = Trace()
        t.marks = [Mark(time:base,kind:.note,text:alias)]
        if speed {
            t.speed = SpeedResult(down:Transfer(bytes:93800000,seconds:8),
                                  up:Transfer(bytes:93500000,seconds:8),transport:"iPerf3")
        }
        let radio = Radio(state:.up,iface:"en0",ssid:ssid,bssid:mac,channel:44,band:"5",width:80,
                          rssi:-52,noise:-92,rate:720,rx:0.3,tx:0.1)
        for i in 0..<(speed ? 88 : 40) {
            let time = base.addingTimeInterval(Double(i)*0.34)
            let reading = Reading(time:time,radio:radio)
            t.readings.append(reading)
            let phase = i<40 ? 0 : i<64 ? 1 : 2
            let p = [Destination.gateway,.home].map { Ping(target:$0,result:ResultPoint(ms:phase == 0 ? 3 : 92)) }
            t.rounds.append(Round(seq:i+1,time:time,sample:reading,room:alias,phase:loads[phase],pings:p))
        }
        return Saved(info:info,trace:t,end:base.addingTimeInterval(40))
    }
    static func ids(_ s:Saved) -> Set<String> { Set(DiagnosticReport(s).findings.map(\.id)) }
    static func main() throws {
        let good = sample(speed:false)
        precondition(ids(good) == ["stable"])
        var fault = sample()
        precondition(ids(fault) == ["uplink","load"])
        let m = DiagnosticReport(fault).markdown
        for privateValue in [alias,ssid,mac,gateway,server,"en0"] { precondition(!m.contains(privateValue)) }
        precondition(m.contains(Language.chinese ? "百兆" : "Check"))
        let row = SpeedRow(fault)!
        precondition(!row.comparable(to:row))
        var metadata = fault.info
        metadata.id = UUID()
        fault = Saved(info:metadata,trace:fault.trace,end:fault.end)
        precondition(row.comparable(to:SpeedRow(fault)!))
        metadata.endpoints?["home"] = "10.23.42.11"
        fault = Saved(info:metadata,trace:fault.trace,end:fault.end)
        precondition(!row.comparable(to:SpeedRow(fault)!))
        metadata.endpoints?["home"] = server
        fault = Saved(info:metadata,trace:fault.trace,end:fault.end)
        fault.trace.speed?.transport = "SSH"
        precondition(!row.comparable(to:SpeedRow(fault)!))
        precondition(!ids(fault).contains("uplink") && ids(fault).contains("ssh"))
        fault.trace.speed?.issue = alias
        let bad = DiagnosticReport(fault)
        precondition(!bad.validThroughput && bad.down == nil && bad.up == nil && !bad.markdown.contains(alias))
        fault = sample()
        fault.trace.readings[5].radio.band = "6"
        precondition(!SpeedRow(fault)!.valid)
        fault = sample()
        fault.trace.speed?.down?.seconds = 0
        precondition(!SpeedRow(fault)!.valid)
        fault = sample()
        fault.trace.speed?.up?.bytes = 500000000
        precondition(ids(fault).contains("asymmetry"))
        fault.trace.rounds[70].pings[0].result = .fail("timeout")
        precondition(ids(fault).contains("loadLoss"))
        var survey = good
        survey.trace.marks += [Mark(time:base,kind:.roam,text:alias),Mark(time:base,kind:.disconnect,text:alias),
                               Mark(time:base.addingTimeInterval(2),kind:.reconnect,text:alias)]
        survey.trace.rounds[0].pings[0].result = .fail("timeout")
        for i in 0..<10 { survey.trace.readings[i].radio.rssi = -80 }
        precondition(ids(survey).isSuperset(of:["handoff","link","loss","coverage"]))
        survey.trace.rounds[1].pings[0].result = .fail("local")
        precondition(ids(survey).contains("target"))
        survey = good
        for i in survey.trace.rounds.indices {
            let time = Double(i) * 0.34
            let delay = (ceil(time/0.524288)*0.524288-time) * 1000
            if delay>20 && delay<110 {
                for j in 0...1 { survey.trace.rounds[i].pings[j].result.ms = delay }
            }
        }
        precondition(ids(survey).isSuperset(of:["shared","cadence"]))
        survey.trace.marks.append(Mark(time:base,kind:.channel,text:"CH"))
        precondition(!ids(survey).contains("cadence"))
        survey = good
        for i in stride(from:0,to:40,by:4) { survey.trace.rounds[i].pings[0].result.ms = 55 }
        precondition(ids(survey).contains("tail") && !ids(survey).contains("cadence"))
        survey = good
        survey.trace.rounds[2].pings[1].result = .fail("timeout")
        precondition(ids(survey).contains("peer"))
        survey.trace.readings.removeAll()
        precondition(ids(survey).contains("identity"))
        let anon = DiagnosticReport(Saved(info:good.info))
        precondition(anon.idle.p95 == nil && anon.loss == nil && !anon.validThroughput)
        let a = KnownAP(good.trace.readings[0])!
        var b = good.trace.readings[0]
        b.radio.channel = 36; b.radio.bssid = "02:AA:00:00:10:02"
        precondition(a.overlaps(KnownAP(b)!))
        b.radio.ssid = "Another"
        precondition(!a.overlaps(KnownAP(b)!))
        precondition(ChannelBlock.members(primary:157,width:80,band:"5") == [149,153,157,161])
        precondition(ChannelBlock.members(primary:161,width:40,band:"5") == [157,161])
        precondition(ChannelBlock.members(primary:44,width:40,band:"5") == [44,48])
        precondition(ChannelBlock.members(primary:13,width:80,band:"6") == [1,5,9,13])
        precondition(ChannelBlock.members(primary:1,width:40,band:"2.4").isEmpty)
        print("PASS · findings, 524 ms positive and negative controls, overlap, before/after, privacy")
        var p = Profile()
        precondition(p.validate(router:"",requireNetwork:true) != nil && p.validate(router:gateway) == nil)
        p.enabled.insert(.home)
        p.server = gateway
        precondition(p.validate(router:gateway) != nil)
        p.server = server
        precondition(p.validate(router:gateway,speed:true) == nil)
        p.transport = .ssh
        precondition(p.validate(router:gateway,speed:true) != nil)
        p.sshAlias = "demo-user@lab-host"
        precondition(p.validate(router:gateway,speed:true) == nil)
        for host in ["-oExample","a b","test@","user@-bad","a;id","a/b","x@y@z","$(pwd)","a\nb"] {
            precondition(!Profile.validSSH(host))
        }
        precondition(InterfaceIPv4.onLAN(client:"10.23.42.8",server:server,mask:0xffffff00))
        for host in ["10.23.42.8","10.23.42.255","10.23.42.0","10.24.42.1","203.0.113.1","127.0.0.1","bad"] {
            precondition(!InterfaceIPv4.onLAN(client:"10.23.42.8",server:host,mask:0xffffff00))
        }
        p.enabled.insert(.media)
        p.service = server
        p.servicePort = "0"
        precondition(p.validate(router:gateway) != nil)
        let payload = Data(#"{"end":{"sum_received":{"bytes":250000000,"seconds":8.0},"sum_sent":{"bytes":100}}}"#.utf8)
        precondition(SpeedEngine.parseIperf(payload,direction:"up",duration:8,status:0).bytes == 250000000)
        precondition(SpeedEngine.parseIperf(payload,direction:"down",duration:8,status:1).event == "error")
        precondition(SpeedEngine.parseIperf(Data(),direction:"up",duration:8,status:0).event == "error")
        precondition(SpeedEngine.iperfArguments(p,"10.23.42.8","down").contains("-R"))
        precondition(!SpeedEngine.iperfArguments(p,"10.23.42.8","up").contains("-R"))
        print("PASS · target validation, local subnet checks, SSH host validation, iPerf3 JSON and direction")
    }
}
