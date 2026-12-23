import Foundation
import AppKit
import UniformTypeIdentifiers

extension Monitor {
    var isSpeed: Bool { run?.bench != nil }
    var testMac: String {
        if !speedMac.isEmpty { return speedMac }
        return radio.bssid ?? speedRows.first?.plan.mac ?? ""
    }
    var speedChoices: [String] {
        var all = Set(names.keys).union(speedRows.map { $0.plan.mac })
        if let actual = radio.bssid { all.insert(actual) }
        if !testMac.isEmpty { all.insert(testMac) }
        return all.sorted { (names[$0] ?? $0) < (names[$1] ?? $1) }
    }
    var localTestAddress:String? {
        #if TESTING
        if let testLocalIP { return testLocalIP }
        #endif
        return InterfaceIPv4.localAddress(radio.iface,for:profile.server)
    }
    var speedBlock: String? {
        if recording { return tr("Recording in progress","正在记录") }
        if radio.state != .up || Date().timeIntervalSince(readTime)>3 { return tr("Waiting for Wi-Fi…","等待 Wi-Fi 读数…") }
        guard let mac = radio.bssid else { return tr("Allow location access to verify the AP.", "请授权定位以识别接入点。") }
        if mac != testMac { return tr("Connected to ","已连接 ") + radio.ap(names) + tr(". Join the selected AP.", "，请连接所选 AP。") }
        if radio.band == nil || radio.channel == nil || radio.width == nil { return tr("Waiting for channel and width","等待信道和频宽") }
        if let reason = profile.validate(router:detectedRouter,requireNetwork:true,speed:true) { return reason }
        if profile.transport == .ssh && (speedScript == nil || SpeedEngine.python == nil) {
            return tr("Install Python 3 on this Mac.", "请在 Mac 上安装 Python 3。")
        }
        if profile.transport == .iperf && SpeedEngine.iperfPath == nil {
            return tr("Install iPerf3 on the Mac or choose SSH in Settings.", "请在 Mac 安装 iPerf3 或在设置中选择 SSH。")
        }
        if localTestAddress == nil { return tr("Use a private server on the same Wi-Fi subnet.", "测速节点需位于 Wi-Fi 的同一个私有子网。") }
        return nil
    }
    func beginSpeed() {
        guard speedBlock == nil, let ch = radio.channel, let width = radio.width,
              let ip = localTestAddress else { return }
        speedIP = ip
        speedMac = testMac
        let plan = BenchPlan(mac:testMac,alias:radio.ap(names),channel:ch,width:width,iface:radio.iface,streams:profile.streams,seconds:profile.seconds,band:radio.band,port:profile.transport == .iperf ? UInt16(profile.iperfPort) : nil)
        start(fixed:false,bench:plan)
    }
    func launchSpeed(_ plan:BenchPlan,_ id:UUID) {
        let engine = SpeedEngine()
        speedEngine = engine
        do {
            try engine.launch(plan:plan,script:speedScript,ip:speedIP,network:profile) { [weak self] event in
                guard let self, self.run?.id == id, !self.finishing else { return }
                self.processSpeed(event,id)
            }
        } catch { failSpeed(tr("Could not launch Python 3 · ","Python 3 启动失败 · ") + error.localizedDescription) }
    }
    func speedLater(_ delay:Double,_ id:UUID,_ body:@escaping(Monitor)->Void) {
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            guard let self, self.run?.id == id, !self.finishing else { return }
            body(self)
        }
    }
    private func stage(_ value:String) {
        phase = value; speedSince = Date(); mark(.phase,value)
    }
    func requestSpeed(_ direction:String) {
        guard let engine = speedEngine, localTestAddress == speedIP else {
            failSpeed(tr("Wi-Fi address changed","Wi-Fi 地址变化")); return
        }
        stage(direction == "down" ? "准备下载" : "准备上传")
        do { try engine.request(direction) }
        catch { failSpeed(tr("Could not start the transfer","测速 会话已关闭")) }
    }
    func processSpeed(_ event:SpeedEvent,_ id:UUID) {
        let down = event.direction == "down"
        let label = down ? loads[1] : loads[2]
        switch event.event {
        case "fallback":
            trace.speed?.fallback = event.detail
            mark(.note,tr("Direct preflight failed. Using SSH · ","直连预检失败，改用 SSH · ") + (event.detail ?? ""))
        case "ready":
            trace.speed?.transport = event.transport ?? "TCP"
            mark(.note,tr("Transport ready · ","数据通道就绪 · ") + (event.transport ?? "TCP"))
            stage(loads[0])
        case "started": stage(label)
        case "result":
            guard phase == label, let n = event.bytes, n>0, let dt = event.seconds, dt>0, dt.isFinite else {
                failSpeed(tr("Invalid transfer result","传输统计不完整")); return
            }
            let value = Transfer(bytes:n,seconds:dt)
            if down { trace.speed?.down = value } else { trace.speed?.up = value }
            mark(.note,phaseLabel(label) + " " + format(value.mbps) + " Mbps · " + format(dt,2) + " s")
            if down {
                stage("间隔")
                speedLater(2,id) { $0.requestSpeed("up") }
            } else {
                stage("收尾")
                speedLater(1.1,id) { m in
                    guard m.readTime >= m.speedSince else { m.failSpeed(tr("AP could not be verified at the end","结束时未能确认 AP")); return }
                    m.speedDone = true; m.stop()
                }
            }
        case "closed" where trace.speed?.up != nil: break
        default:
            let error: String
            if profile.transport == .iperf { error = event.detail ?? tr("iPerf3 exited", "iPerf3 进程已退出") }
            else if phase == "连接中" {
                error = tr("Check SSH login, host key and remote Python 3","检查 SSH 免密登录、主机密钥与远程 Python 3") + " · " + (event.detail ?? "SSH")
            } else {
                error = phaseLabel(phase) + tr(" interrupted. Check the wired server.","中断，请检查有线测速节点。") + " " + (event.detail ?? "")
            }
            failSpeed(error + (event.kind.map { " · " + $0 } ?? ""))
        }
    }
    func failSpeed(_ reason:String) {
        guard isSpeed && !finishing else { return }
        trace.speed?.issue = reason
        stop()
    }
    func endSpeed(_ reason:String) {
        speedEngine?.cancel()
        speedEngine = nil
        if !speedDone {
            if trace.speed?.issue == nil { trace.speed?.issue = reason }
            mark(.note,tr("Test stopped · ","测速中止 · ") + (trace.speed?.issue ?? reason))
        } else { mark(.note,tr("Speed test complete","测速完成")) }
    }
    func readSpeeds() {
        let key = UUID()
        speedRequest = key
        let records = history.filter { $0.info.bench != nil }
        DispatchQueue.global(qos:.utility).async {
            let rows = records.compactMap { item -> SpeedRow? in
                guard let s = try? Archive.load(item.url) else { return nil }
                return SpeedRow(s)
            }
            DispatchQueue.main.async {
                if key == self.speedRequest { self.speedRows = rows }
            }
        }
    }
    func exportSpeeds(_ rows:[SpeedRow]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "WalkFi-Speed-" + stamp("yyyyMMdd-HHmmss").string(from:Date()) + ".csv"
        panel.begin { choice in
            guard choice == .OK, let url = panel.url else { return }
            do { try SpeedRow.csv(rows).write(to:url,options:.atomic) }
            catch { self.errors = error.localizedDescription }
        }
    }
}
