import Foundation
import SystemConfiguration
import Darwin

// The bundle declares en and zh-Hans. Test executables can exercise both languages.
enum Language {
    static let chinese: Bool = {
        #if TESTING
        if let test = ProcessInfo.processInfo.environment["WALKFI_TEST_LANG"] { return test.hasPrefix("zh") }
        #endif
        return (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
    }()
}
func tr(_ en: String, _ zh: String) -> String { Language.chinese ? zh : en }

/// Internal phase and mark IDs keep v1 recordings readable in either language.
func phaseLabel(_ phase: String) -> String {
    let labels = ["空闲":"Idle", "下载":"Download", "上传":"Upload", "混合":"Mixed",
                  "连接中":"Connecting", "准备下载":"Preparing download", "准备上传":"Preparing upload",
                  "间隔":"Cooldown", "收尾":"Finishing", "走动中":"In transit"]
    return Language.chinese ? phase : labels[phase] ?? phase
}
func namedLocation(_ name:String) -> String { name == transit ? phaseLabel(transit) : name }

enum TransportChoice: String, Codable, CaseIterable {
    case iperf, ssh
    var label:String { self == .iperf ? "iPerf3" : "SSH + Python" }
}

struct Profile: Codable, Equatable {
    var gateway = "" // Empty follows the router on the current Wi-Fi service.
    var server = ""
    var auxiliary = ""
    var remote = ""
    var service = ""
    var servicePort = "443"
    var enabled: Set<Destination> = [.gateway]
    var rooms = (1...5).map { tr("Point ", "测点 ") + String($0) }
    var transport: TransportChoice = .iperf
    var sshAlias = ""
    var iperfPort = "5201"
    var streams = 4
    var seconds = 8
    var fast = false
    var slowPing = false
    var addresses: [String:String] {
        [Destination.gateway.rawValue:gateway, Destination.home.rawValue:server,
         Destination.lab.rawValue:auxiliary, Destination.wan.rawValue:remote, Destination.media.rawValue:service]
    }
    func address(_ d: Destination, router: String) -> String {
        d == .gateway && gateway.isEmpty ? router : addresses[d.rawValue] ?? ""
    }
    func port(_ d: Destination) -> UInt16? { d == .media ? UInt16(servicePort) : nil }
    func validate(router: String, requireNetwork: Bool = false, speed: Bool = false) -> String? {
        let targets: Set<Destination> = speed ? [.gateway,.home] : enabled
        if targets.isEmpty { return tr("Choose a probe target in Settings.", "请在设置中选择探测目标。") }
        for d in Destination.allCases where targets.contains(d) {
            if d == .gateway && gateway.isEmpty && router.isEmpty {
                if !requireNetwork { continue }
                return tr("No Wi-Fi gateway detected. Set the router IPv4 address.", "无法识别 Wi-Fi 网关，请在设置中填写路由器 IPv4 地址。")
            }
            if !Echo.validIP(address(d,router:router)) {
                return d.name + tr(" needs a valid IPv4 address.", "需要有效的 IPv4 地址。")
            }
            if d == .media && UInt16(servicePort) ?? 0 == 0 { return tr("Invalid service port.", "服务端口无效。") }
        }
        if targets.contains(.gateway) && targets.contains(.home) && address(.gateway,router:router) == server {
            return tr("Use separate addresses for the router and the wired server.", "路由器与有线节点需使用不同的地址。")
        }
        if speed {
            if transport == .iperf && UInt16(iperfPort) ?? 0 == 0 { return tr("Invalid iPerf3 port.", "iPerf3 端口无效。") }
            if transport == .ssh && !Self.validSSH(sshAlias) { return tr("Enter an SSH host alias or user@host.", "请填写 SSH 主机别名或 user@host。") }
            if ![1,4].contains(streams) || ![5,8,12].contains(seconds) { return tr("Check stream count and duration.", "请检查测速连接数和时长。") }
        }
        return nil
    }
    static func validSSH(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 160 else { return false }
        return value.split(separator:"@", omittingEmptySubsequences:false).count <= 2 &&
               value.split(separator:"@", omittingEmptySubsequences:false).allSatisfy { part in
                   !part.isEmpty && part.first != "-" && part.utf8.allSatisfy {
                       (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,46,95].contains($0)
                   }
               }
    }
    mutating func tidy() {
        func clean(_ s: String) -> String { s.trimmingCharacters(in:.whitespacesAndNewlines) }
        gateway = clean(gateway); server = clean(server); auxiliary = clean(auxiliary); remote = clean(remote)
        service = clean(service); servicePort = clean(servicePort); sshAlias = clean(sshAlias); iperfPort = clean(iperfPort)
        rooms = rooms.map { String(clean($0).prefix(24)) }
    }
    var locationsValid: Bool {
        rooms.count == 5 && Set(rooms).count == 5 && rooms.allSatisfy { !$0.isEmpty && ![transit,"In transit"].contains($0) }
    }
    static let key = "profile.v2"
    static func read(from defaults:UserDefaults) -> Profile {
        if let data = defaults.data(forKey:key), let profile = try? JSONDecoder().decode(Profile.self, from:data),profile.locationsValid { return profile }
        var profile = Profile()
        profile.fast = defaults.bool(forKey:"fast")
        profile.slowPing = defaults.bool(forKey:"slowPing")
        let previous = (defaults.dictionary(forKey:"aliases") as? [String:String] ?? [:]).values
        let names = Array(Set(previous.filter{ !$0.isEmpty && $0 != transit })).sorted()
        if names.count == 5 { profile.rooms = names }
        return profile
    }
}

/// Read the router of the Wi-Fi service, not the global default route (which could be a VPN).
enum InterfaceIPv4 {
    static func router(for iface:String) -> String {
        guard !iface.isEmpty,
              let store = SCDynamicStoreCreate(nil, "WalkFi.Router" as CFString,nil,nil),
              let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] else { return "" }
        for k in keys {
            guard let dict = SCDynamicStoreCopyValue(store,k as CFString) as? [String:Any],
                  dict["InterfaceName"] as? String == iface, let ip = dict["Router"] as? String,
                  Echo.validIP(ip) else { continue }
            return ip
        }
        return ""
    }
    static func number(_ ip: String) -> UInt32? {
        var v = in_addr()
        guard inet_pton(AF_INET,ip,&v) == 1 else { return nil }
        return UInt32(bigEndian:v.s_addr)
    }
    static func onLAN(client:String, server:String, mask:UInt32) -> Bool {
        guard let a = number(client), let b = number(server), a != b, mask > 0, a & mask == b & mask,
              Echo.validIP(client), Echo.validIP(server), b & ~mask != 0, b & ~mask != ~mask else { return false }
        return (b >> 24 == 10) || (b >> 20 == 0xac1) || (b >> 16 == 0xc0a8)
    }
    static func localAddress(_ iface: String, for server:String) -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard !iface.isEmpty, getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(first) }
        var current = head
        while let ptr = current {
            let entry = ptr.pointee
            current = entry.ifa_next
            guard String(cString:entry.ifa_name) == iface, let addr = entry.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET), let netmask = entry.ifa_netmask else { continue }
            var ip = addr.withMemoryRebound(to:sockaddr_in.self,capacity:1) { $0.pointee.sin_addr }
            let mask = netmask.withMemoryRebound(to:sockaddr_in.self,capacity:1) { UInt32(bigEndian:$0.pointee.sin_addr.s_addr) }
            var str = [CChar](repeating:0,count:Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET,&ip,&str,socklen_t(str.count)) != nil else { continue }
            let client = String(cString:str)
            if onLAN(client:client,server:server,mask:mask) { return client }
        }
        return nil
    }
}
