import Foundation

enum FindingLevel: Int { case critical, attention, information, good }

struct Finding: Identifiable {
    let id:String
    let level:FindingLevel
    let title:String
    let evidence:String
    let action:String
}

struct ChannelBlock {
    // Enumerate only channels whose constituent 20 MHz subchannels are unambiguous.
    // This is a comparison of observations, not a list of permitted channels.
    static func members(primary:Int, width:Int, band:String) -> [Int] {
        if width == 20 && primary > 0 { return [primary] }
        guard [40,80,160].contains(width) else { return [] }
        let count = width / 20
        var starts = [Int]()
        if band == "5" {
            starts = width == 160 ? [36,100] : [36,52,100,116,132,149]
            if width == 40 { starts += starts.map { $0 + 8 } }
        }
        if band == "6" { starts = Array(stride(from:1,through:233-4*(count-1),by:4*count)) }
        for start in starts {
            let block = (0..<count).map { start + $0*4 }
            if block.contains(primary) { return block }
        }
        return []
    }
    static func label(_ values:[Int]) -> String {
        guard let a = values.first, let b = values.last else { return "—" }
        return a == b ? String(a) : "\(a)–\(b)"
    }
}

struct DiagnosticReport:Identifiable {
    let id:UUID
    let apCount:Int
    let context:Radio?
    let target:Destination?
    let count:Int
    let idle:Stats
    let allTargets:[(Destination,Stats)]
    let loss:Double?
    let signal:Int?
    let validThroughput:Bool
    let down:Double?
    let up:Double?
    let downP95:Double?
    let upP95:Double?
    let roams:Int
    let drops:Int
    let changes:Int
    let sharedSlow:Int
    let sharedTotal:Int
    let findings:[Finding]

    static func matchedCadence(_ rounds:[Round],_ target:Destination) -> (Int,Int)? {
        // Exploratory test only. Freeze phase at the first slow reply and
        // require both halves of a 1024 TU period to have supporting samples.
        guard rounds.count >= 35 else { return nil }
        let slow = rounds.compactMap { r -> Double? in
            guard let p = r.pings.first(where:{$0.target == target}), let ms = p.result.ms, ms > 20 else { return nil }
            return r.time.timeIntervalSinceReferenceDate + p.offset + ms/1000
        }
        guard let origin = slow.first, let end = slow.last, slow.count >= 5, end-origin >= 4 else { return nil }
        var slots = Set<Int>(), hits = 0
        for time in slow.dropFirst() {
            let index = ((time-origin)/0.524288).rounded()
            if abs(time-origin-index*0.524288) <= 0.010 {
                hits += 1
                slots.insert(Int(index))
            }
        }
        guard hits*5 >= (slow.count-1)*4, slots.count >= 4, slots.contains(where:{$0%2 != 0}) else { return nil }
        return (hits,slow.count-1)
    }

    init(_ session: Saved) {
        let info = session.info, trace = session.trace
        id = info.id
        let observations = trace.readings.map(\.radio).filter { $0.state == .up }
        let macs = Set(observations.compactMap(\.bssid))
        apCount = macs.count
        let radio = observations.last
        context = radio
        let idleRows = trace.rounds.filter { $0.phase == loads[0] }
        let primary = Destination.allCases.first { info.targets.contains($0) }
        target = primary
        let t = primary ?? .gateway
        count = trace.rounds.count
        let baseline = Stats(idleRows,t)
        idle = baseline
        allTargets = info.targets.map{ ($0,Stats(idleRows,$0)) }
        let ratio = t == .media ? baseline.failure : baseline.loss
        loss = ratio
        let rss = observations.compactMap(\.rssi).sorted()
        let medianDB = rss.isEmpty ? nil : rss[rss.count/2]
        signal = medianDB
        let row = SpeedRow(session)
        let completeSpeed = row?.valid == true
        validThroughput = completeSpeed
        let mbDown = completeSpeed ? row?.speed.down?.mbps : nil
        let mbUp = completeSpeed ? row?.speed.up?.mbps : nil
        down = mbDown; up = mbUp
        let dl = Stats(trace.rounds.filter { $0.phase == loads[1] },t)
        let ul = Stats(trace.rounds.filter { $0.phase == loads[2] },t)
        downP95 = dl.p95; upP95 = ul.p95
        let m = trace.marks
        let lostLink = m.filter { $0.kind == .disconnect }
        let handoffs = m.filter { $0.kind == .roam }
        let channels = m.filter { $0.kind == .channel }
        roams = handoffs.count
        drops = lostLink.count
        changes = channels.count
        let paired = idleRows.filter { $0.result(.gateway)?.ms != nil && $0.result(.home)?.ms != nil }
        let common = paired.filter { ($0.result(.gateway)?.ms ?? 0) > 20 && ($0.result(.home)?.ms ?? 0) > 20 }
        sharedTotal = paired.count; sharedSlow = common.count
        var result = [Finding]()
        func add(_ id:String, _ level:FindingLevel, _ title:String, _ evidence:String, _ action:String) {
            result.append(Finding(id:id,level:level,title:title,evidence:evidence,action:action))
        }
        let n = baseline.count - baseline.errors - baseline.lost
        let local = t == .gateway || t == .home || t == .lab
        let mixed = macs.count > 1 || !channels.isEmpty || !handoffs.isEmpty || m.contains { $0.kind == .wifi }
        let partial = session.end == nil || session.skipped != 0 || m.contains { $0.kind == .gap } ||
                      (info.fixed && trace.rounds.count != pingRounds && trace.rounds.count != 90)
        if partial || (row != nil && !completeSpeed) {
            add("incomplete",.critical,tr("Incomplete test","测试不完整"),
                tr("The recording has a gap, ended early or failed validation. Throughput is excluded from recommendations.",
                   "采样有缺口、测试提前结束或未通过校验。吞吐量不参与建议。"),
                tr("Check Replay for the stop event. Repeat at a fixed point with a stable connection.",
                   "回看结束前的事件。确认连接稳定后，在原位置复测。"))
        }
        if !lostLink.isEmpty {
            let interruptions = lostLink.compactMap { stop in
                m.first { $0.kind == .reconnect && $0.time >= stop.time }?.time.timeIntervalSince(stop.time)
            }
            add("link",.critical,tr("Wi-Fi link interrupted","Wi-Fi 链路中断"),
                tr("\(lostLink.count) disconnects. Longest observed recovery \(format(interruptions.max(),2)) s.",
                   "断开 \(lostLink.count) 次，最长可观测重连时间 \(format(interruptions.max(),2)) 秒。"),
                tr("Repeat the route both ways. Compare signal near each handoff and check the AP disconnect log before changing roaming thresholds.",
                   "往返走同一路线，核对交界处信号和 AP 断开日志，再决定是否调整漫游阈值。"))
        }
        if !handoffs.isEmpty || !channels.isEmpty {
            let affected = handoffs.filter { event in
                trace.rounds.contains { r in
                    abs(r.time.timeIntervalSince(event.time)) <= 2 && (r.result(t)?.timeout == true || (r.result(t)?.ms ?? 0)>20)
                }
            }.count
            add("handoff",affected > 0 ? .attention : .information,tr("Review transitions","核对切换点"),
                tr("\(handoffs.count) AP changes, \(channels.count) channel changes. \(affected) AP changes had a slow reply or timeout within ±2 s.",
                   "切换 AP \(handoffs.count) 次，改变信道 \(channels.count) 次。有 \(affected) 次切换前后 2 秒出现慢包或超时。"),
                tr("Open the timeline. Compare the same transition in reverse before changing coverage or steering.",
                   "在时间轴定位事件，反向走测验证同一交界点，再决定是否调整覆盖与引导。"))
        }
        if let lower = rss.first, !rss.isEmpty {
            let weak = rss.filter { $0 <= -70 }.count
            if weak*5 >= rss.count {
                add("coverage",.attention,tr("Check coverage","检查覆盖"),
                    tr("\(weak)/\(rss.count) readings at or below −70 dBm. Minimum \(lower) dBm.",
                       "\(weak)/\(rss.count) 个强度读数不高于 −70 dBm，最低 \(lower) dBm。"),
                    tr("Repeat near the same AP. If delay improves, inspect placement, obstacles and client-to-AP signal before raising power.",
                       "靠近同一 AP 复测。若延迟改善，优先检查摆位、遮挡和 AP 收到的终端信号。"))
            }
        }
        if baseline.errors > 0 || (baseline.lost == baseline.count && baseline.count > 0) {
            add("target",.critical,tr("Verify the probe target","检查探测目标"),
                tr("\(baseline.errors) errors and \(baseline.lost) timeouts in \(baseline.count) idle probes.",
                   "空闲探测 \(baseline.count) 次，错误 \(baseline.errors) 次，超时 \(baseline.lost) 次。"),
                tr("Verify the address, local network permission and ICMP or TCP service. Check with a wired peer before attributing failures to radio loss.",
                   "检查地址、本地网络权限、ICMP 或 TCP 服务，用有线终端交叉验证。"))
        } else if baseline.lost > 0 {
            add("loss",.critical,tr("Idle probe timeouts","空闲探测超时"),
                tr("\(baseline.lost)/\(baseline.count) timed out. A timeout is a missing response within one second.",
                   "\(baseline.lost)/\(baseline.count) 次探测在 1 秒内未收到响应。"),
                tr("Probe a second wired destination. Check whether timeouts coincide with a roam, weak signal or a single unresponsive host.",
                   "增加第二个有线目标，核对超时是否伴随切换、弱信号或只出现在单个目标。"))
        }
        if info.targets.contains(.gateway) && info.targets.contains(.home) {
            let second = Stats(idleRows,.home)
            if second.count > 0 && second.errors + second.lost > 0 && baseline.errors + baseline.lost == 0 {
                add("peer",.attention,tr("LAN server missed probes","有线节点探测异常"),
                    tr("The router replied throughout. The LAN server had \(second.lost) timeouts and \(second.errors) errors.",
                       "路由器全部响应，有线节点出现 \(second.lost) 次超时和 \(second.errors) 次错误。"),
                    tr("Check the server’s ICMP policy, load and switch port from another wired host.",
                       "从另一台有线主机检查服务器的 ICMP 策略、负载及交换机端口。"))
            }
        }
        for d in info.targets where d != t && d != .home {
            let probe = Stats(idleRows,d)
            if probe.lost + probe.errors > 0 {
                let action:String
                switch d {
                case .media:
                    action = tr("Verify that the TCP service listens on this port. A refusal indicates a service error.",
                                "检查服务是否监听指定 TCP 端口。服务拒绝连接与 ICMP 超时应分开判断。")
                case .wan:
                    action = tr("Compare the router and another internet host. External paths can fail while Wi-Fi remains healthy.",
                                "对照路由器和另一外网目标，排查外部路径或对端限速。")
                default:
                    action = tr("Check host reachability and ICMP policy from a wired peer.","用有线主机复核连通性和 ICMP 策略。")
                }
                add("secondary-"+d.rawValue,.attention,d.name + tr(" probe failures","探测失败"),
                    tr("\(probe.lost) timeouts and \(probe.errors) errors in \(probe.count) probes.",
                       "\(probe.count) 轮探测，超时 \(probe.lost) 次，错误 \(probe.errors) 次。"),action)
            }
        }
        if local && !mixed && !partial && !macs.isEmpty && lostLink.isEmpty,
           let (aligned,total) = Self.matchedCadence(idleRows,t) {
            add("cadence",.attention,tr("Regular delay spikes","延迟尖峰有固定节奏"),
                tr("After the first spike, \(aligned)/\(total) slow replies align with a 524.288 ms grid (±10 ms).",
                   "以首次尖峰为起点，后续 \(aligned)/\(total) 个慢包落在 524.288 ms 周期的 ±10 ms 内。"),
                tr("Compare another client on this AP and repeat with a different primary channel. This pattern alone cannot identify AWDL or AP scheduling.",
                   "让另一台终端同步测同一 AP，再换主信道复测。单凭周期无法确认 AWDL 或 AP 调度。"))
        }
        if common.count >= 2 {
            add("shared",.attention,tr("Both local paths slowed","两个局域网目标同步变慢"),
                tr("\(common.count)/\(paired.count) paired replies exceeded 20 ms on both paths.",
                   "\(paired.count) 轮双目标回复中，\(common.count) 轮均超过 20 ms。"),
                tr("Check a second client at the same time. Synchronized delays across clients point to the AP or a shared path.",
                   "用另一台终端同步验证。若不同终端同时变慢，再查 AP 调度和公共链路。"))
        }
        if n < 20 {
            add("samples",.information,tr("Collect a longer baseline","补充空闲样本"),
                tr("\(n) successful idle replies. A small sample makes P95 unstable.",
                   "空闲有效回复 \(n) 次，样本偏少，P95 容易受个别慢包影响。"),
                tr("Run the 40-probe baseline at a fixed point without bulk traffic.",
                   "暂停大流量传输，在固定位置完成 40 轮空闲测试。"))
        } else if local && ((baseline.p95 ?? 0) >= 10 || (baseline.avg ?? 0) >= 5) && common.count < 2 {
            add("tail",.attention,tr("Idle latency above reference","空闲延迟高于参考值"),
                tr("Mean \(format(baseline.avg,2)) ms, P95 \(format(baseline.p95,2)) ms. \(baseline.over) replies exceeded 20 ms.",
                   "均值 \(format(baseline.avg,2)) ms，P95 \(format(baseline.p95,2)) ms，\(baseline.over) 次超过 20 ms。"),
                tr("Keep width and position fixed. Change only the primary channel and compare three runs. Use a second wired target as a control.",
                   "固定频宽和位置，只改变主信道，各测三次。增加第二个有线目标作为对照。"))
        }
        if !local {
            add("nonlocal",.information,tr("Add a local control","增加局域网对照"),
                tr("Internet or service latency includes other paths and application behavior.", "互联网或服务延迟也包含其他链路与应用行为。"),
                tr("Enable the router probe to isolate local Wi-Fi issues.","同时探测路由器，帮助判断问题是否在本地。"))
        }
        if completeSpeed, let d = mbDown, let u = mbUp {
            let rate = observations.compactMap(\.rate).sorted()
            let phy = rate.isEmpty ? 0 : rate[rate.count/2]
            if (85...99.9).contains(d) && (85...99.9).contains(u) && phy >= 200 && row?.speed.transport != "SSH" {
                add("uplink",.attention,tr("Check for a 100 Mbps uplink","检查上联是否只有百兆"),
                    tr("↓ \(format(d)) / ↑ \(format(u)) Mbps with median Wi-Fi TX rate \(format(phy,0)) Mbps.",
                       "下载 \(format(d))、上传 \(format(u)) Mbps，无线发送协商速率中位数 \(format(phy,0)) Mbps。"),
                    tr("Check negotiated speed at the AP and switch. If both are gigabit, verify rate limits, then test via cable.",
                       "查看 AP 和交换机两端的协商速率。若为千兆，排查限速策略并用有线连接复测。"))
            }
            if max(u,d) > 100 && max(u,d) > 3*min(u,d) {
                add("asymmetry",.attention,tr("Uneven throughput","上下行不对称"),
                    tr("Download \(format(d)) Mbps and upload \(format(u)) Mbps.", "下载 \(format(d)) Mbps，上传 \(format(u)) Mbps。"),
                    tr("Check AP-side receive signal and retries. Swap clients and repeat with the same stream count.",
                       "查看 AP 侧接收信号和重传率。换终端后按相同连接数复测。"))
            }
            if row?.speed.transport == "SSH" {
                add("ssh",.information,tr("SSH data path","当前为 SSH 数据通道"),
                    tr("Encryption and CPU load can affect throughput.", "加密和 CPU 负载可能影响吞吐量。"),
                    tr("Compare SSH runs with each other or repeat with iPerf3.","仅与其他 SSH 结果比较，或使用 iPerf3 复测。"))
            }
        }
        if local && !partial && (row == nil || completeSpeed), let base = baseline.p95, n >= 20 {
            let busy = [dl,ul].filter { $0.count - $0.lost - $0.errors >= 8 }
            if let worst = busy.compactMap(\.p95).max(), worst >= base + 25 {
                add("load",.attention,tr("Delay under load","满载延迟升高"),
                    tr("Idle P95 \(format(base)) ms. Worst loaded P95 \(format(worst)) ms (+\(format(worst-base)) ms).",
                       "空闲 P95 为 \(format(base)) ms，满载最高 P95 为 \(format(worst)) ms，增加 \(format(worst-base)) ms。"),
                    tr("Repeat at about 70% of peak. Check queueing, airtime use and retries if delay falls.",
                       "限速至峰值约 70% 复测。若延迟明显回落，检查排队、信道利用率和重传。"))
            }
            if dl.lost + ul.lost + dl.errors + ul.errors > 0 {
                add("loadLoss",.attention,tr("Missing replies during transfers","传输期间探测失败"),
                    tr("\(dl.lost+ul.lost) timeouts and \(dl.errors+ul.errors) errors under load.",
                       "满载时出现 \(dl.lost+ul.lost) 次超时和 \(dl.errors+ul.errors) 次错误。"),
                    tr("Compare both directions with a wired control and a lower offered load.", "对照有线结果，降低传输负载后分别复测两个方向。"))
            }
        }
        if macs.isEmpty {
            add("identity",.information,tr("AP identity unavailable","未能识别 AP"),
                tr("The recording contains no BSSID. Channel alone cannot identify a radio.", "记录缺少 BSSID。单凭信道无法识别接入点。"),
                tr("Allow location access and repeat to track individual access points.", "授权定位后复测，才能区分不同接入点。"))
        }
        if !result.contains(where:{$0.level.rawValue < FindingLevel.information.rawValue}), local, n >= 20 {
            add("stable",.good,tr("No major issues observed","本次未见明显异常"),
                tr("Idle mean \(format(baseline.avg,2)) ms, P95 \(format(baseline.p95,2)) ms. No timeouts on the primary target.",
                   "空闲平均 \(format(baseline.avg,2)) ms，P95 \(format(baseline.p95,2)) ms。主要目标无超时。"),
                tr("Repeat when adjacent APs are busy. Keep the same client and position.", "邻近 AP 繁忙时在原位置用相同终端再次验证。"))
        }
        findings = result.sorted { $0.level.rawValue < $1.level.rawValue }
    }

    /// Strict allowlist. Do not export the title, identifiers, network details, notes or untrusted errors.
    var markdown:String {
        var lines = ["# WalkFi · " + tr("AP diagnostics","AP 排障报告"),"",
                     tr("Anonymized summary. Results describe this sample only.","匿名摘要。结论仅针对本次采样。"),"",
                     "- " + tr("Probes","探测轮数") + " · \(count)",
                     "- " + tr("Idle target","空闲目标") + " · " + (target?.name ?? "—"),
                     "- " + tr("Median RSSI","信号中位数") + " · " + (signal.map(String.init) ?? "—") + " dBm",
                     "- " + tr("Mean","平均值") + " · " + format(idle.avg,2) + " ms",
                     "- P95 · " + format(idle.p95,2) + " ms",
                     "- " + tr("Timeouts / errors","超时 / 错误") + " · \(idle.lost) / \(idle.errors)",
                     "- " + tr("AP changes / disconnects","AP 切换 / 断开") + " · \(roams) / \(drops)"]
        if let r = context, let ch = r.channel {
            lines.append("- " + tr("Last channel / width","末次信道 / 频宽") + " · CH \(ch) / " + (r.width.map(String.init) ?? "—") + " MHz")
        }
        if validThroughput { lines.append("- ↓ / ↑ · \(format(down)) / \(format(up)) Mbps") }
        if allTargets.count > 1 {
            lines += ["","## " + tr("Idle probes by target","空闲分目标统计"),"",
                      tr("| Target | Count | Mean (ms) | P95 (ms) | Timeouts | Errors |",
                         "| 目标 | 轮数 | 平均 (ms) | P95 (ms) | 超时 | 错误 |"),"|---|---:|---:|---:|---:|---:|"]
            for (d,s) in allTargets {
                lines.append("| \(d.name) | \(s.count) | \(format(s.avg,2)) | \(format(s.p95,2)) | \(s.lost) | \(s.errors) |")
            }
        }
        for finding in findings {
            lines += ["","## " + finding.title,"",finding.evidence,"",finding.action]
        }
        return lines.joined(separator:"\n") + "\n"
    }
}
