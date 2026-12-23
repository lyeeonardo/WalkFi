import Foundation
import Darwin

struct SpeedEvent: Decodable {
    var event: String
    var direction: String?
    var bytes: Int64?
    var seconds: Double?
    var kind: String?
    var detail: String?
    var transport: String?
}

final class SpeedEngine {
    private let process = Process()
    private var child: Process?
    private var iperf: (network:Profile, client:String, receive:(SpeedEvent)->Void)?
    static var iperfPath:String? {
        ["/opt/homebrew/bin/iperf3","/usr/local/bin/iperf3","/opt/local/bin/iperf3"]
            .first { FileManager.default.isExecutableFile(atPath:$0) }
    }
    private let input = Pipe()
    private let output = Pipe()
    private var closed = false
    static var python: String? {
        ["/opt/homebrew/bin/python3","/usr/local/bin/python3","/usr/bin/python3"].first { FileManager.default.isExecutableFile(atPath:$0) }
    }
    static func iperfArguments(_ network:Profile, _ ip:String, _ mode:String) -> [String] {
        ["-4","-c",network.server,"-p",network.iperfPort,"-B",ip,"-P",String(network.streams),
         "-t",String(network.seconds),"-J","--connect-timeout","4000"] + (mode == "down" ? ["-R"] : [])
    }
    static func parseIperf(_ data:Data, direction:String, duration:Int, status:Int32) -> SpeedEvent {
        if status == 0, let root = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
           root["error"] == nil, let end = root["end"] as? [String:Any],
           let receiver = end["sum_received"] as? [String:Any],
           let bytes = receiver["bytes"] as? NSNumber, bytes.int64Value > 0,
           let time = receiver["seconds"] as? Double, time.isFinite, time >= 0.7*Double(duration),
           time <= Double(duration)+6 {
            return SpeedEvent(event:"result",direction:direction,bytes:bytes.int64Value,seconds:time)
        }
        return SpeedEvent(event:"error",detail:tr("iPerf3 failed. Check the server, port and firewall.",
                                                  "iPerf3 测速失败，请核对服务、端口和防火墙。"))
    }
    func launch(plan:BenchPlan,script:URL?,ip:String,network:Profile,receive:@escaping(SpeedEvent)->Void) throws {
        if network.transport == .iperf {
            guard Self.iperfPath != nil else { throw CocoaError(.fileNoSuchFile) }
            iperf = (network,ip,receive)
            receive(SpeedEvent(event:"ready",transport:"iPerf3"))
            return
        }
        guard let script else { throw CocoaError(.fileNoSuchFile) }
        guard let python = Self.python else { throw CocoaError(.fileNoSuchFile) }
        process.executableURL = URL(fileURLWithPath:python)
        process.arguments = ["-I","-u",script.path,plan.iface,ip,String(plan.streams),String(plan.seconds),network.server,network.sshAlias]
        process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        try process.run()
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos:.userInitiated).async {
            var pending = Data()
            let decoder = JSONDecoder()
            // A phase starts after one JSON line. Never wait for a full buffer.
            var chunk = [UInt8](repeating:0,count:4096)
            while true {
                let bytes = Darwin.read(reader.fileDescriptor,&chunk,4096)
                if bytes < 0 && errno == EINTR { continue }
                if bytes <= 0 { break }
                pending.append(contentsOf:chunk.prefix(bytes))
                while let end = pending.firstIndex(of:10) {
                    if let event = try? decoder.decode(SpeedEvent.self,from:pending[..<end]) {
                        DispatchQueue.main.async { receive(event) }
                    }
                    pending.removeSubrange(...end)
                }
            }
            DispatchQueue.main.async { receive(SpeedEvent(event:"closed")) }
        }
    }
    func request(_ phase:String) throws {
        if let config = iperf {
            guard !closed, child == nil, let path = Self.iperfPath, ["down","up"].contains(phase) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let job = Process()
            job.executableURL = URL(fileURLWithPath:path)
            job.arguments = Self.iperfArguments(config.network,config.client,phase)
            let pipe = Pipe()
            job.standardOutput = pipe
            job.standardError = FileHandle.nullDevice
            job.standardInput = FileHandle.nullDevice
            try job.run()
            child = job
            config.receive(SpeedEvent(event:"started",direction:phase))
            let reader = pipe.fileHandleForReading
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                let data = reader.readDataToEndOfFile()
                job.waitUntilExit()
                let result = Self.parseIperf(data,direction:phase,duration:config.network.seconds,status:job.terminationStatus)
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.closed, self.child === job else { return }
                    self.child = nil
                    config.receive(result)
                }
            }
            return
        }
        guard process.isRunning && !closed else { throw CocoaError(.fileWriteUnknown) }
        try input.fileHandleForWriting.write(contentsOf:Data((phase+"\n").utf8))
    }
    func cancel() {
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        if let child, child.isRunning { child.terminate() }
        child = nil
        iperf = nil
    }
    deinit { cancel() }
}
