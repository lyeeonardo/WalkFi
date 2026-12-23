import Foundation
import Darwin

/// Optional real process test. Both ends bind exclusively to loopback.
@main struct IperfLoopback {
    static func main() throws {
        guard let path = SpeedEngine.iperfPath else {
            print("SKIP · iPerf3 not installed")
            return
        }
        let ip = "127.0.0.1"
        var network = Profile()
        network.server = ip
        network.iperfPort = String(Int.random(in:53000...60000))
        network.streams = 1
        network.seconds = 1
        let plan = BenchPlan(mac:"02:AA:00:00:00:10",alias:"test",channel:44,width:80,iface:"lo0",streams:1,seconds:1)
        let server = Process()
        server.executableURL = URL(fileURLWithPath:path)
        server.arguments = ["-4","-s","-B",ip,"-p",network.iperfPort]
        server.standardOutput = FileHandle.nullDevice
        try server.run()
        defer {
            if server.isRunning { server.terminate() }
            server.waitUntilExit()
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.4))
        guard server.isRunning else { throw NSError(domain:"Loopback server could not bind",code:1) }
        var events = [SpeedEvent]()
        let client = SpeedEngine()
        defer { client.cancel() }
        try client.launch(plan:plan,script:nil,ip:ip,network:network) { events.append($0) }
        for mode in ["down","up"] {
            try client.request(mode)
            let deadline = Date().addingTimeInterval(6)
            while events.last?.event == "started" && Date()<deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.05))
            }
            guard let result = events.last, result.event=="result", result.direction==mode,
                  let n = result.bytes,n>0,let dt = result.seconds,dt > 0 else {
                throw NSError(domain:events.last?.detail ?? "Timed out",code:2)
            }
            print("PASS · iPerf3 loopback",mode,"bytes",n,"seconds",format(dt,3))
        }
        precondition(events.map { $0.event } == ["ready","started","result","started","result"])
    }
}
