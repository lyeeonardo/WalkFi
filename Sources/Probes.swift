import Foundation
import Darwin

enum Destination: String, CaseIterable, Identifiable, Codable {
    case gateway, home, lab, wan, media
    var id: String { rawValue }
    var name: String {
        switch self {
        case .gateway: return tr("Router","路由器")
        case .home: return tr("LAN server","有线节点")
        case .lab: return tr("LAN peer","局域网对照")
        case .wan: return tr("Internet","互联网")
        case .media: return tr("TCP service","TCP 服务")
        }
    }
}
struct ResultPoint: Codable {
    var ms: Double?
    var error: String?
    static func fail(_ reason: String) -> Self { Self(error: reason) }
    var timeout: Bool { error == "timeout" }
}
enum Echo {
    static func validIP(_ host: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, host, &addr) == 1 && (1...223).contains(UInt32(bigEndian:addr.s_addr) >> 24) && UInt32(bigEndian:addr.s_addr) >> 24 != 127 && UInt32(bigEndian:addr.s_addr) & 255 != 255
    }
    // ICMPv4 echo, 56 data bytes. Match the random payload too, since Darwin
    // can deliver replies intended for other unprivileged ICMP sockets.
    static func packet() -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 64)
        p[0] = 8
        for i in 4..<20 { p[i] = .random(in: 0...255) }
        var sum = 0
        for i in stride(from: 0, to: p.count, by: 2) { sum += Int(p[i]) * 256 + Int(p[i+1]) }
        while sum > 65535 { sum = (sum & 65535) + (sum >> 16) }
        let check = 65535 - sum
        p[2] = UInt8(check >> 8); p[3] = UInt8(check & 255)
        return p
    }
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    static func measure(_ host: String, port: UInt16?, interface: String) -> ResultPoint {
        guard validIP(host) else { return .fail(tr("Invalid IP","IP 无效")) }
        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = (port ?? 0).bigEndian
        inet_pton(AF_INET, host, &dest.sin_addr)
        var index = if_nametoindex(interface)
        guard index > 0 else { return .fail(tr("No Wi-Fi interface","无 Wi-Fi 接口")) }
        let tcp = port != nil
        let fd = socket(AF_INET, tcp ? SOCK_STREAM : SOCK_DGRAM, tcp ? IPPROTO_TCP : IPPROTO_ICMP)
        guard fd >= 0 else { return .fail("socket \(errno)") }
        defer { close(fd) }
        guard setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout.size(ofValue: index))) == 0 else { return .fail("bind \(errno)") }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return .fail("fcntl \(errno)") }
        let bytes: [UInt8] = tcp ? [] : packet()
        let start = now()
        let rc = withUnsafePointer(to: &dest) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa -> Int in
                let size = socklen_t(MemoryLayout<sockaddr_in>.size)
                if tcp { return Int(connect(fd, sa, size)) }
                return bytes.withUnsafeBytes { sendto(fd, $0.baseAddress, $0.count, 0, sa, size) }
            }
        }
        func elapsed() -> ResultPoint { .init(ms: Double(now() - start) / 1e6) }
        if tcp && rc == 0 { return elapsed() }
        if tcp ? errno != EINPROGRESS : rc != bytes.count { return .fail("send \(errno)") }
        var pollInfo = pollfd(fd: fd, events: Int16(tcp ? POLLOUT : POLLIN), revents: 0)
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            let left = 1_000_000_000 - Int64(now() - start)
            if left <= 0 { return .fail("timeout") }
            let ready = poll(&pollInfo, 1, Int32((left + 999_999) / 1_000_000))
            if ready == 0 { return .fail("timeout") }
            if ready < 0 {
                if errno == EINTR { continue }
                return .fail("poll \(errno)")
            }
            if tcp {
                var code: Int32 = 0
                var len = socklen_t(MemoryLayout.size(ofValue: code))
                if getsockopt(fd, SOL_SOCKET, SO_ERROR, &code, &len) != 0 { return .fail("TCP \(errno)") }
                if code != 0 { return .fail(code == ECONNREFUSED ? tr("Connection refused","连接被拒") : "TCP \(code)") }
                return elapsed()
            }
            var source = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &source) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    buf.withUnsafeMutableBytes { recvfrom(fd, $0.baseAddress, $0.count, 0, sa, &len) }
                }
            }
            if n < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                return .fail("recv \(errno)")
            }
            guard source.sin_addr.s_addr == dest.sin_addr.s_addr, n >= 20 else { continue }
            let i = (buf[0] >> 4 == 4) ? 4 * Int(buf[0] & 15) : 0
            if n >= i + 20, buf[i] == 0, buf[i+1] == 0, buf[(i+8)..<(i+20)].elementsEqual(bytes[8..<20]) { return elapsed() }
        }
    }
}
