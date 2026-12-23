import Foundation

@main struct Check {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        let store = Archive(folder:root)
        let start = Date()
        var r = Radio(state:.up,iface:"en0",ssid:"home",bssid:"AA:BB:CC:DD:EE:01",channel:149,band:"5",width:80,rssi:-55)
        var detector = Changes()
        func check(_ i:Double, _ expected:[Mark.Kind]) {
            let events = detector.update(Reading(time:start.addingTimeInterval(i),radio:r))
            precondition(events.map{$0.kind} == expected, "Unexpected events at \(i)")
        }
        check(0,[])
        r.rssi = -70
        check(1,[])
        r.bssid = "AA:BB:CC:DD:EE:02"
        check(2,[.roam])
        r.channel = 44
        check(3,[.channel])
        r.bssid = "AA:BB:CC:DD:EE:03";r.channel = 36
        check(4,[.roam,.channel])
        r.ssid = "New"
        check(5,[.wifi])
        r.state = .down
        check(6,[.disconnect])
        check(7,[])
        r.state = .up
        check(8,[.reconnect])
        r.bssid = nil
        check(9,[])
        check(20,[.gap])
        r.bssid = "AA:BB:CC:DD:EE:04"
        check(21,[])
        r.width = 40; check(22,[.channel])
        r.width = 80; r.channel = 149
        precondition(r.group == "149–161")
        check(23,[.channel])
        r.bssid = nil; r.channel = nil
        check(23.5,[])
        r.bssid = "AA:BB:CC:DD:EE:05"; r.channel = 36
        check(24,[.roam,.channel])
        let reading = Reading(time:start,radio:r)
        let info = RunInfo(start:start,title:"=x",targets:[.gateway,.home],interval:0.34,fixed:true,initialRoom:"Point A",wanIP:"203.0.113.10",wifiSeconds:1)
        let url = try store.begin(info)
        store.append(.reading(reading))
        store.append(.mark(Mark(time:start,kind:.note,text:"见,标记\"")))
        for seq in (1...102).reversed() {
            let result: ResultPoint = seq == 102 ? .fail("timeout") : seq == 101 ? .fail("socket 1") : ResultPoint(ms:Double(seq))
            let round = Round(seq:seq,time:start.addingTimeInterval(Double(seq)*0.34),sample:reading,room:"Point A",phase:seq<=75 ? "空闲" : "上传",pings:[Ping(target:.gateway,result:result),Ping(target:.home,result:ResultPoint(ms:1))])
            store.append(.round(round))
        }
        try store.finish()
        let saved = try Archive.load(url)
        let quick = try Archive.load(url,roundsOnly:true)
        precondition(saved.skipped == 0 && saved.end != nil && saved.trace.marks.count == 1)
        precondition(saved.trace.rounds.first!.seq == 1 && quick.trace.rounds.count == 102 && quick.trace.readings.count==0)
        let stats = Stats(saved.trace.rounds,.gateway)
        precondition(stats.avg == 50.5 && stats.p95 == 95 && stats.peak == 100 && stats.over == 80)
        precondition(stats.count == 102 && stats.lost == 1 && stats.errors == 1 && abs(stats.loss! - (100.0/101)) < 0.00001)
        precondition(Summary.make(saved,target:.gateway).count == 2)
        let csv = Archive.csv(saved,names:[:])
        try csv.write(to:root.deletingLastPathComponent().appendingPathComponent("fixture.csv"))
        precondition(String(data:csv,encoding:.utf8)!.contains("'=x"))
        print("PASS • Wi-Fi transitions, reconnect, gaps, stats, loss vs local errors, grouping, journal, CSV")
    }
}
