import Foundation
import CoreWLAN
import Darwin

let transit = "走动中"
struct Radio: Codable {
    enum State: String, Codable { case up = "已连接", down = "未连接", off = "已关闭", unknown = "暂无读数" }
    var state: State = .unknown
    var iface = ""
    var ssid: String?
    var bssid: String?
    var channel: Int?
    var band: String?
    var width: Int?
    var rssi: Int?
    var noise: Int?
    var rate: Double?
    var rx: Double?
    var tx: Double?
    var name: String {
        if let n = ssid { return n }
        switch state {
        case .up: return tr("Wi-Fi connected","Wi-Fi 已连接")
        case .down: return tr("Disconnected","未连接")
        case .off: return tr("Wi-Fi off","Wi-Fi 已关闭")
        case .unknown: return tr("Waiting for Wi-Fi","暂无读数")
        }
    }
    var ch: String { channel.map { String($0) } ?? "—" }
    var spectrum: String { [band.map { $0 + " GHz" },width.map { "\($0) MHz" }].compactMap{$0}.joined(separator: " · ") }
    var shortID: String { bssid.map { String($0.suffix(8)) } ?? tr("Unknown","未识别") }
    func ap(_ names: [String:String]) -> String { bssid.flatMap { names[$0] } ?? shortID }
    var group: String {
        guard band == "5", width == 80, let c = channel else { return "" }
        let members = ChannelBlock.members(primary:c,width:80,band:"5")
        return members.isEmpty ? "" : ChannelBlock.label(members)
    }
}
struct Reading: Codable {
    var time: Date
    var radio: Radio
}
final class WiFiSource: NSObject, CWEventDelegate {
    private let queue = DispatchQueue(label:"walkfi.radio",qos:.userInitiated)
    private let client = CWWiFiClient.shared()
    private var timer: DispatchSourceTimer?
    private var prior: (time: Double, name: String, rx: UInt32, tx: UInt32)?
    var receive: ((Reading)->Void)?
    var status: ((Bool)->Void)?
    func start(_ seconds: Double) {
        queue.async {
            self.client.delegate = self
            var ok = true
            for t in [CWEventType.bssidDidChange, .ssidDidChange, .linkDidChange, .powerDidChange] {
                do { try self.client.startMonitoringEvent(with:t) } catch { ok = false }
            }
            let listening = ok
            DispatchQueue.main.async { self.status?(listening) }
            let timer = DispatchSource.makeTimerSource(queue:self.queue)
            self.timer?.cancel()
            self.timer = timer
            timer.schedule(deadline:.now(), repeating:seconds, leeway:.milliseconds(12))
            timer.setEventHandler { [weak self] in self?.read() }
            timer.resume()
        }
    }
    func setInterval(_ seconds: Double) {
        queue.async { self.timer?.schedule(deadline:.now(),repeating:seconds,leeway:.milliseconds(12)) }
    }
    private func changed() {
        queue.async { self.read() }
        queue.asyncAfter(deadline:.now() + 0.15) { self.read() }
    }
    func bssidDidChangeForWiFiInterface(withName interfaceName: String) { changed() }
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) { changed() }
    func linkDidChangeForWiFiInterface(withName interfaceName: String) { changed() }
    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) { changed() }
    func clientConnectionInterrupted() { changed() }
    func clientConnectionInvalidated() { changed() }
    private func read() {
        let snap = capture()
        DispatchQueue.main.async { self.receive?(snap) }
    }
    func capture() -> Reading {
        var radio = Radio()
        guard let wifi = client.interface() else { return Reading(time: Date(), radio:radio) }
        radio.iface = wifi.interfaceName ?? ""
        if !wifi.powerOn() { radio.state = .off; prior = nil; return Reading(time: Date(), radio:radio) }
        let ch = wifi.wlanChannel()
        let signal = wifi.rssiValue()
        let noise = wifi.noiseMeasurement()
        let rate = wifi.transmitRate()
        let connected = (-120 ... -1).contains(signal) || rate > 0 || wifi.interfaceMode().rawValue == 1
        if !connected {
            radio.state = .down; prior = nil
            return Reading(time:Date(),radio:radio)
        }
        radio.state = .up
        if let c = ch, c.channelNumber > 0 {
            radio.channel = c.channelNumber
            radio.band = [1:"2.4",2:"5",3:"6"][c.channelBand.rawValue]
            radio.width = [1:20,2:40,3:80,4:160][c.channelWidth.rawValue]
        }
        if (-120 ... -1).contains(signal) { radio.rssi = signal }
        if (-130 ... -1).contains(noise) { radio.noise = noise }
        if rate.isFinite && rate > 0 { radio.rate = rate }
        if let id = wifi.bssid()?.uppercased(), id.count == 17, !["00:00:00:00:00:00","02:00:00:00:00:00","FF:FF:FF:FF:FF:FF"].contains(id) { radio.bssid = id }
        if let name = wifi.ssid(), !name.isEmpty { radio.ssid = name }
        traffic(&radio)
        return Reading(time:Date(), radio:radio)
    }
    private func traffic(_ radio: inout Radio) {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let head = first else { return }
        defer { freeifaddrs(head) }
        var current: UnsafeMutablePointer<ifaddrs>? = head
        while let ptr = current {
            let entry = ptr.pointee
            current = entry.ifa_next
            guard entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  String(cString:entry.ifa_name) == radio.iface, let bytes = entry.ifa_data else { continue }
            let data = bytes.assumingMemoryBound(to:if_data.self).pointee
            let t = ProcessInfo.processInfo.systemUptime
            if let old = prior, old.name == radio.iface, t-old.time < 4 {
                let dt = t-old.time
                if dt < 0.12 { return }
                let rx = Double(data.ifi_ibytes &- old.rx)*8e-6/dt
                let tx = Double(data.ifi_obytes &- old.tx)*8e-6/dt
                if rx < 15000 && tx < 15000 { radio.rx = rx; radio.tx = tx }
            }
            prior = (t, radio.iface, data.ifi_ibytes,data.ifi_obytes)
            return
        }
    }
}
