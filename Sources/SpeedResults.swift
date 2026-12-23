import Foundation

struct BenchPlan: Codable {
    var mac: String
    var alias: String
    var channel: Int
    var width: Int
    var iface: String
    var streams = 4
    var seconds = 8
    var idleCount = pingRounds
    var band: String? = nil
    var port: UInt16? = nil
    var effectiveBand:String { band ?? "5" }

    func mismatch(_ r: Radio) -> String? {
        if r.state != .up || r.iface != iface { return tr("Wi-Fi connection interrupted","Wi-Fi 连接中断") }
        if r.bssid != mac { return tr("AP changed or identity lost","接入点已变化或无法确认") }
        if r.channel != channel || r.band != effectiveBand || r.width != width { return tr("Channel, band or width changed","信道或频宽已变化") }
        return nil
    }
}

struct Transfer: Codable {
    var bytes: Int64
    var seconds: Double
    var mbps: Double { Double(bytes) * 8e-6 / seconds }
}

struct SpeedResult: Codable {
    var down: Transfer?
    var up: Transfer?
    var issue: String?
    var transport: String?
    var fallback: String?
    var pathLabel: String { transport ?? (down == nil && up == nil ? "—" : "TCP") }
}

struct SpeedRow: Identifiable {
    let id: UUID
    let time: Date
    let plan: BenchPlan
    let speed: SpeedResult
    let server: String
    let router:String
    var endpointPort: UInt16? { plan.port }
    let signal: Double?
    let issue: String?
    let gateway: [Stats]
    let home: [Stats]
    var valid: Bool { issue == nil }
    func stats(_ d: Destination) -> [Stats] { d == .home ? home : gateway }
    init?(_ s: Saved) {
        guard let test = s.info.bench else { return nil }
        id = s.info.id
        time = s.info.start
        plan = test
        server = s.info.ip(.home)
        router = s.info.ip(.gateway)
        let result = s.trace.speed ?? SpeedResult()
        speed = result
        let rss = s.trace.readings.compactMap { $0.radio.rssi }.sorted()
        signal = rss.isEmpty ? nil : Double(rss[rss.count/2])
        let phases = loads.prefix(3).map { phase in s.trace.rounds.filter { $0.phase == phase } }
        let g = phases.map { Stats($0,.gateway) }, h = phases.map { Stats($0,.home) }
        gateway = g; home = h
        if let reason = result.issue { issue = reason }
        else if s.skipped > 0 || s.end == nil || s.trace.readings.isEmpty || result.down == nil || result.up == nil {
            issue = tr("Incomplete recording","记录不完整")
        } else if [result.down,result.up].compactMap({$0}).contains(where:{$0.bytes <= 0 || $0.seconds <= 0 || !$0.mbps.isFinite}) {
            issue = tr("Invalid transfer result","传输读数无效")
        } else if s.trace.readings.contains(where:{ test.mismatch($0.radio) != nil }) {
            issue = tr("AP or channel changed","接入点或信道变化")
        } else if g[0].count != test.idleCount || h[0].count != test.idleCount ||
                  (g+h).contains(where:{ $0.count < 3 || $0.errors > 0 }) {
            issue = tr("Probes missing or local errors","探测缺失或本地错误")
        } else { issue = nil }
    }
    static func csv(_ rows: [SpeedRow]) -> Data {
        let f = stamp("yyyy-MM-dd HH:mm:ss Z")
        var out = ["time,ap,bssid,channel,band_ghz,width_mhz,median_dbm,streams,download_mbps,upload_mbps,target,phase,probes,avg_ms,p95_ms,max_ms,over20_count,loss_pct,errors,valid,issue,transport,direct_error"]
        for r in rows {
            let b = r.plan
            let head = [f.string(from:r.time),b.alias,b.mac,String(b.channel),b.effectiveBand,String(b.width),format(r.signal,0),String(b.streams),
                        format(r.speed.down?.mbps,2),format(r.speed.up?.mbps,2)]
            for t in [Destination.gateway,.home] {
                for (i,s) in r.stats(t).enumerated() {
                    let vals = [t.name,phaseLabel(loads[i]),String(s.count),format(s.avg,3),format(s.p95,3),format(s.peak,3),String(s.over),format(s.loss,3),String(s.errors),r.valid ? "1":"0",r.issue ?? "",r.speed.pathLabel,r.speed.fallback ?? ""]
                    out.append((head+vals).map { Archive.escaped($0 == "—" ? "" : $0) }.joined(separator:","))
                }
            }
        }
        return Data(("\u{feff}"+out.joined(separator:"\r\n")+"\r\n").utf8)
    }
}
