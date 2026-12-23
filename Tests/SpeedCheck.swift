import Foundation
import SwiftUI
import AppKit

@main @MainActor struct SpeedCheck {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let src = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        let store = Archive(folder:root.appendingPathComponent(UUID().uuidString))
        let suite = "WalkFi-Test-" + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let m = Monitor(store:store,preferences:prefs)
        m.profile.gateway = "10.23.42.1"
        m.profile.server = "10.23.42.9"
        m.profile.sshAlias = "test-server"
        m.profile.transport = .ssh
        m.testLocalIP = "10.23.42.8"
        let point = m.room
        let mac = "AA:BB:CC:DD:EE:01"
        let r = Radio(state:.up,iface:"en0",ssid:"Test",bssid:mac,channel:149,band:"5",width:80,rssi:-56)
        func refresh() { m.observe(Reading(time:Date(),radio:r)) }
        refresh()
        m.page = 3
        m.speedMac = mac
        m.speedScript = src.appendingPathComponent("Tests/FakeSession.py")
        m.speedIP = m.testLocalIP!
        m.offlineEcho = 4.25
        let plan = BenchPlan(mac:mac,alias:"AP A",channel:m.radio.channel!,width:m.radio.width!,iface:m.radio.iface,streams:4,seconds:2,idleCount:pingRounds)
        m.start(fixed:false,bench:plan)
        let deadline = Date().addingTimeInterval(85)
        var phase = ""
        while m.recording && Date()<deadline {
            refresh()
            if m.phase != phase { phase = m.phase; print("Phase",phase,"rounds",m.sent) }
            RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        }
        guard let url = store.list().first?.url else { fatalError("not saved") }
        let s = try Archive.load(url)
        let row = SpeedRow(s)!
        print("Test",s.info.title,"issue",row.issue ?? "none","download",format(row.speed.down?.mbps),"upload",format(row.speed.up?.mbps),"skips",s.skipped)
        for i in 0...2 { print(loads[i],row.gateway[i].count,format(row.gateway[i].p95),format(row.home[i].p95)) }
        guard row.valid, s.skipped==0 else { print(s.trace.marks.map{$0.text});exit(2) }
        try Archive.csv(s,names:[:]).write(to:root.appendingPathComponent("walk.csv"))
        try SpeedRow.csv([row]).write(to:root.appendingPathComponent("comparison.csv"))
        precondition(row.speed.down!.mbps == 400 && row.speed.up!.mbps == 200 && row.gateway[0].count==40 && row.home[0].count==40)
        precondition(row.speed.transport == "SSH" && row.speed.fallback?.contains("OSError 65") == true)
        precondition(m.phase == "空闲" && m.room==point)
        refresh()
        m.start(fixed:false,bench:plan)
        var moved = r; moved.channel = 157
        m.observe(Reading(time:Date(),radio:moved))
        RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        let fail = SpeedRow(try Archive.load(store.list().first!.url))!
        precondition(!fail.valid && fail.issue == plan.mismatch(moved) && !m.recording)
        print("PASS · worker IPC, 40 idle, SSH fallback, rates, round trip, export, abort on channel change")
        refresh()
        m.start(fixed:true)
        let end = Date().addingTimeInterval(18)
        while m.recording && Date()<end {
            refresh()
            RunLoop.main.run(until:Date().addingTimeInterval(0.3))
        }
        let fixed = try Archive.load(store.list().first!.url)
        precondition(!m.recording && fixed.info.fixed && fixed.trace.rounds.count == 40)
        print("PASS · fixed 40",format(fixed.elapsed,2))
        precondition(fixed.info.ip(.gateway) == "10.23.42.1" && fixed.info.ip(.home).isEmpty)
        precondition(s.info.ip(.home) == "10.23.42.9")
        precondition(!String(decoding:tryData(s),as:UTF8.self).contains("test-server"))
        print("PASS · endpoints frozen per run and no SSH aliases in logs")
    }
    static func tryData(_ s:Saved) -> Data { try! JSONEncoder().encode(s.info) }
}
