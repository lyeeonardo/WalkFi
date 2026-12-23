import Foundation

enum ArchiveError: Error { case unreadable, closed }
final class Archive {
    let root: URL
    let queue = DispatchQueue(label:"walkfi.storage",qos:.utility)
    private var writer: FileHandle?
    var failure: ((String)->Void)?
    init(folder: URL? = nil) {
        root = folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("WalkFi/Records", isDirectory:true)
    }
    static func line(_ entry: Entry) throws -> Data {
        var data = try JSONEncoder().encode(entry)
        data.append(10)
        return data
    }
    func begin(_ info: RunInfo) throws -> URL {
        let url = root.appendingPathComponent(info.file)
        try queue.sync {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try Self.line(.start(info)).write(to:url,options:.withoutOverwriting)
            writer = try FileHandle(forWritingTo:url)
            try writer?.seekToEnd()
        }
        return url
    }
    func append(_ entry: Entry) {
        queue.async {
            guard let f = self.writer else { return }
            do { try f.write(contentsOf:Self.line(entry)) }
            catch {
                try? f.close(); self.writer = nil
                DispatchQueue.main.async { self.failure?(error.localizedDescription) }
            }
        }
    }
    func finish() throws {
        try queue.sync {
            guard let f = writer else { throw ArchiveError.closed }
            defer { try? f.close(); writer = nil }
            try f.write(contentsOf:Self.line(.end(Date())))
            try f.synchronize()
        }
    }
    static func header(_ url: URL) throws -> RunInfo {
        let file = try FileHandle(forReadingFrom:url)
        defer { try? file.close() }
        let d = try file.read(upToCount:8192) ?? Data()
        guard case let .start(info) = try JSONDecoder().decode(Entry.self, from:d.prefix(while:{$0 != 10})) else { throw ArchiveError.unreadable }
        return info
    }
    func list() -> [Archived] {
        let files = (try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? []
        return files.filter{$0.pathExtension == "walk"}.compactMap { url -> Archived? in
            guard let i = try? Self.header(url) else { return nil }
            return Archived(info:i,url:url)
        }.sorted { $0.info.start > $1.info.start }
    }
    static func load(_ url: URL, roundsOnly: Bool = false) throws -> Saved {
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        var s = Saved(info:try header(url))
        let decoder = JSONDecoder()
        for d in data.split(separator:10) {
            if roundsOnly && !d.starts(with:Data("{\"round\"".utf8)) { continue }
            guard let e = try? decoder.decode(Entry.self,from:d) else { s.skipped += 1; continue }
            switch e {
            case .reading(let r): s.trace.readings.append(r)
            case .mark(let m): s.trace.marks.append(m)
            case .round(let r): s.trace.rounds.append(r)
            case .end(let t): s.end = t
            case .speed(let v): s.trace.speed = v
            case .start: break
            }
        }
        s.trace.rounds.sort { $0.seq < $1.seq }
        return s
    }
    static func escaped(_ x: String) -> String {
        var v = x
        if let first = x.trimmingCharacters(in:.whitespacesAndNewlines).first, "=+-@".contains(first), Double(x) == nil { v = "'" + x }
        return "\"" + v.replacingOccurrences(of:"\"",with:"\"\"") + "\""
    }
    static func csv(_ s: Saved, names: [String:String]) -> Data {
        let f = stamp("yyyy-MM-dd HH:mm:ss.SSS Z")
        var rows = [(Date,String)]()
        func dec(_ v: Double?) -> String { v.map { format($0,3) } ?? "" }
        func fields(_ r: Radio) -> [String] {
            [r.nameForExport,r.iface,r.ssid ?? "",r.bssid ?? "",r.bssid.flatMap{names[$0]} ?? "",r.band ?? "",r.ch,
             r.width.map(String.init) ?? "",r.rssi.map(String.init) ?? "",r.noise.map(String.init) ?? "",dec(r.rate),dec(r.rx),dec(r.tx)]
        }
        func add(_ t: Date, _ cells:[String]) {
            let line = [f.string(from:t),s.info.title] + cells + Array(repeating:"",count:max(0,30-cells.count))
            rows.append((t,line.map(escaped).joined(separator:",")))
        }
        let blank = Array(repeating:"",count:7)
        for r in s.trace.readings { add(r.time,["wifi","","","",""] + fields(r.radio) + blank + ["",""]) }
        for m in s.trace.marks {
            add(m.time, ["event"] + Array(repeating:"",count:24) + [m.kind.title,m.label(names)])
        }
        for r in s.trace.rounds {
            for p in r.pings {
                let t = r.time.addingTimeInterval(p.offset)
                let a = ["probe",String(r.seq),namedLocation(r.room),phaseLabel(r.phase),dec(t.timeIntervalSince(r.sample.time)*1000)]
                let b = [p.target.name,s.info.ip(p.target),p.target != .media ? "ICMP" : "TCP",s.info.port(p.target).map(String.init) ?? "",dec(p.result.ms),p.result.error ?? "ok",String(Int(s.info.interval*1000))]
                add(t,a + fields(r.sample.radio) + b + ["",""])
            }
        }
        if let b = s.info.bench, let speed = s.trace.speed {
            for (name, value) in [("下载",speed.down),("上传",speed.up)] {
                guard let v = value else { continue }
                let x = Radio(state:.up,iface:b.iface,bssid:b.mac,channel:b.channel,band:b.effectiveBand,width:b.width)
                let first = s.trace.rounds.first { $0.phase == name }?.time ?? s.info.start
                let detail = [Destination.home.name,s.info.ip(.home),speed.pathLabel,"","",speed.issue ?? "ok","","",""]
                let values = [dec(v.mbps),String(v.bytes),dec(v.seconds)]
                add(first,["speed","",b.alias,phaseLabel(name),""] + fields(x) + detail + values)
            }
        }
        var content = "\u{feff}time,session,type,round,room,load,sample_age_ms,state,interface,ssid,bssid,alias,band_ghz,channel,width_mhz,rssi_dbm,noise_dbm,tx_phy_mbps,rx_interface_mbps,tx_interface_mbps,target,ipv4,protocol,port,rtt_ms,status,interval_ms,event,description,goodput_mbps,received_bytes,duration_s\r\n"
        rows.sort { $0.0 < $1.0 }
        for line in rows { content += line.1 + "\r\n" }
        return Data(content.utf8)
    }
}
