import Foundation

let pingRounds = 40
let loads = ["空闲","下载","上传","混合"]
func format(_ x: Double?, _ decimals: Int = 1) -> String {
    guard let v = x, v.isFinite else { return "—" }
    return String(format:"%.*f",decimals,v)
}
func pct(_ v: Double?) -> String { v.map { format($0) + "%" } ?? "—" }
func stamp(_ pattern: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier:"en_US_POSIX")
    f.dateFormat = pattern
    return f
}
let wall = stamp("HH:mm:ss")
let accurate = stamp("HH:mm:ss.SSS")
let day = stamp("MM/dd HH:mm:ss")
func duration(_ dt: Double) -> String {
    let n = max(0,Int(dt))
    return n >= 3600 ? String(format:"%d:%02d:%02d",n/3600,n/60%60,n%60) : String(format:"%02d:%02d",n/60,n%60)
}

struct Mark: Codable, Identifiable {
    enum Kind: String, Codable { case roam = "接入点", wifi = "换网络", channel = "信道", disconnect = "断开", reconnect = "连接", room = "位置", note = "标记", phase = "负载", gap = "采样中断" }
    var id = UUID()
    var time: Date
    var kind: Kind
    var text: String
    var oldID: String?
    var newID: String?
    func label(_ names: [String:String]) -> String {
        func display(_ id: String) -> String { names[id] ?? String(id.suffix(8)) }
        if let a = oldID, let b = newID {
            return display(a) + " → " + display(b) + (text.isEmpty ? "" : " · " + text)
        }
        return kind == .phase || kind == .room ? phaseLabel(text) : text
    }
}

struct Changes {
    var prev: Reading?
    var lastUp: Radio?
    var down: Date?
    var idTime = Date.distantPast
    var channelTime = Date.distantPast
    mutating func update(_ reading: Reading) -> [Mark] {
        let t = reading.time, r = reading.radio
        var marks = [Mark]()
        defer { prev = reading }
        if let p = prev, t.timeIntervalSince(p.time) > 4 || t < p.time {
            marks.append(Mark(time:t,kind:.gap,text:t < p.time ? tr("System time changed","系统时钟已调整") : tr("Sampling gap ","读数间隔 ") + format(t.timeIntervalSince(p.time)) + " s"))
            lastUp = nil; down = nil
        }
        if r.state == .unknown { return marks }
        guard r.state == .up else {
            if lastUp != nil && down == nil {
                down = t
                marks.append(Mark(time:t,kind:.disconnect,text:r.state == .off ? tr("Wi-Fi off","Wi-Fi 已关闭") : tr("Wi-Fi disconnected","Wi-Fi 链路断开")))
            }
            return marks
        }
        if let d = down {
            marks.append(Mark(time:t,kind:.reconnect,text:tr("Reconnected after ~","重新连接 · 约 ") + format(t.timeIntervalSince(d),2) + " s"))
        }
        down = nil
        // Retain briefly unavailable fields across a transient read during handoff.
        defer {
            var stable = r
            if r.bssid != nil { idTime = t }
            else if t.timeIntervalSince(idTime) <= 2 { stable.bssid = lastUp?.bssid; stable.ssid = r.ssid ?? lastUp?.ssid }
            if r.channel != nil { channelTime = t }
            else if t.timeIntervalSince(channelTime) <= 2 {
                stable.channel = lastUp?.channel; stable.width = lastUp?.width; stable.band = lastUp?.band
            }
            lastUp = stable
        }
        guard let old = lastUp else { return marks }
        if let a = old.ssid, let b = r.ssid, a != b {
            marks.append(Mark(time:t,kind:.wifi,text:a + " → " + b))
        } else if let a = old.bssid, let b = r.bssid, a != b {
            let signal = old.rssi != nil && r.rssi != nil ? "\(old.rssi!) → \(r.rssi!) dBm" : ""
            marks.append(Mark(time:t,kind:.roam,text:signal,oldID:a,newID:b))
        }
        if let a = old.channel, let b = r.channel {
            let changeBand = old.band != nil && r.band != nil && old.band != r.band
            let changeWidth = old.width != nil && r.width != nil && old.width != r.width
            if a != b || changeBand || changeWidth {
                func detail(_ radio: Radio) -> String {
                    let band = changeBand ? (radio.band ?? "") + " GHz " : ""
                    let width = changeWidth ? " / \(radio.width ?? 0) MHz" : ""
                    return band + "CH " + radio.ch + width
                }
                marks.append(Mark(time:t,kind:.channel,text:detail(old) + " → " + detail(r)))
            }
        }
        return marks
    }
}

struct RunInfo: Codable, Identifiable {
    var id = UUID()
    var start: Date
    var title: String
    var targets: [Destination]
    var interval: Double
    var fixed: Bool
    var initialRoom: String
    var wanIP: String
    var wifiSeconds: Double
    var bench: BenchPlan? = nil
    var endpoints: [String:String]? = nil
    var tcpPort: UInt16? = nil
    func ip(_ d: Destination) -> String { endpoints?[d.rawValue] ?? (d == .wan ? wanIP : "") }
    func port(_ d: Destination) -> UInt16? { d == .media ? tcpPort : nil }
    var file: String { stamp("yyyyMMdd-HHmmss").string(from:start) + "-" + id.uuidString.prefix(8) + ".walk" }
}
struct Ping: Codable {
    var target: Destination
    var result: ResultPoint
    var offset: Double = 0
}
struct Round: Codable {
    var seq: Int
    var time: Date
    var sample: Reading
    var room: String
    var phase: String
    var pings: [Ping]
    func result(_ destination: Destination) -> ResultPoint? { pings.first { $0.target == destination }?.result }
}
struct Stats {
    var count = 0, lost = 0, errors = 0, over = 0
    var avg: Double?, p95: Double?, peak: Double?
    var loss: Double? { count > errors ? 100*Double(lost)/Double(count-errors) : nil }
    var overRate: Double? { count > lost+errors ? 100*Double(over)/Double(count-lost-errors) : nil }
    var failure: Double? { count == 0 ? nil : 100*Double(lost+errors)/Double(count) }
    init<C: Collection>(_ rounds: C, _ target: Destination) where C.Element == Round {
        var values = [Double]()
        for r in rounds {
            guard let p = r.result(target) else { continue }
            count += 1
            if let x = p.ms { values.append(x); if x > 20 { over += 1 } }
            else if p.timeout { lost += 1 } else { errors += 1 }
        }
        guard !values.isEmpty else { return }
        values.sort()
        avg = values.reduce(0,+)/Double(values.count)
        p95 = values[Int(ceil(Double(values.count)*0.95))-1]
        peak = values.last
    }
}
struct Trace {
    var speed: SpeedResult?
    var readings: [Reading] = []
    var marks: [Mark] = []
    var rounds: [Round] = []
    var latest: Date { max(readings.last?.time ?? .distantPast, rounds.last?.time ?? .distantPast, marks.last?.time ?? .distantPast) }
    mutating func insert(_ r: Round) {
        if let last = rounds.last, last.seq > r.seq, let i = rounds.lastIndex(where: { $0.seq < r.seq }) {
            rounds.insert(r,at:i+1)
        } else if let last = rounds.last, last.seq > r.seq { rounds.insert(r,at:0) }
        else { rounds.append(r) }
    }
}
enum Entry: Codable { case start(RunInfo), reading(Reading), mark(Mark), round(Round), speed(SpeedResult), end(Date) }
struct Archived: Identifiable {
    let info: RunInfo
    let url: URL
    var id: UUID { info.id }
}
struct Saved {
    let info: RunInfo
    var trace = Trace()
    var end: Date?
    var skipped = 0
    var elapsed: Double { (end ?? trace.latest).timeIntervalSince(info.start) }
}
struct GroupKey: Hashable {
    var room: String, phase: String, mac: String, band: String, channel: String, width: Int
    init(_ r: Round) {
        let x = r.sample.radio
        room = r.room; phase = r.phase; mac = x.bssid ?? ""; channel = x.ch; band = x.band ?? "—"; width = x.width ?? 0
    }
}
struct Summary: Identifiable {
    let id = UUID()
    let info: RunInfo
    let key: GroupKey
    let stats: Stats
    let rssi: Double?
    let rx: Double?
    let tx: Double?
    let time: Date
    static func make(_ run: Saved, target: Destination) -> [Summary] {
        guard run.info.targets.contains(target) else { return [] }
        let groups = Dictionary(grouping:run.trace.rounds, by:GroupKey.init)
        return groups.map { key, rounds in
            var unique = Set<Date>()
            let radio = rounds.compactMap { unique.insert($0.sample.time).inserted ? $0.sample.radio : nil }
            func mean(_ a:[Double]) -> Double? { a.isEmpty ? nil : a.reduce(0,+) / Double(a.count) }
            return Summary(info:run.info,key:key,stats:Stats(rounds,target),
                           rssi:mean(radio.compactMap{$0.rssi.map(Double.init)}),rx:mean(radio.compactMap{$0.rx}),
                           tx:mean(radio.compactMap{$0.tx}),time:rounds[0].time)
        }.sorted { $0.time < $1.time }
    }
}

extension Mark.Kind {
    var title: String {
        let labels: [Self:String] = [.roam:"AP change",.wifi:"Network",.channel:"Channel",.disconnect:"Disconnect",
                                    .reconnect:"Reconnect",.room:"Position",.phase:"Load",.note:"Note",.gap:"Gap"]
        return tr(labels[self] ?? rawValue,rawValue)
    }
}
extension Radio {
    var nameForExport: String { state == .up ? tr("Connected","已连接") : Radio(state:state).name }
}
