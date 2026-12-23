import SwiftUI

struct SpeedPanel: View {
    @ObservedObject var model: Monitor
    @State private var showAll = false
    private var records: [SpeedRow] { model.speedRows.filter { $0.plan.mac == model.testMac } }
    private var selected: SpeedRow? { records.first { $0.id == model.speedFocus } ?? records.first }
    private var rows: [SpeedRow] {
        records.filter { $0.valid || showAll }.sorted { a,b in
            if a.plan.channel != b.plan.channel { return a.plan.channel < b.plan.channel }
            return a.time > b.time
        }
    }
    private var target: Destination { model.speedTarget }
    private var active: Bool { model.isSpeed }
    private var path: String {
        if active && model.phase == "连接中" {
            return model.trace.speed?.fallback == nil ? tr("Preflight","直连预检") : tr("SSH preflight","SSH 预检")
        }
        return (active ? model.trace.speed : selected?.speed)?.pathLabel ?? "—"
    }
    private var focusTitle: String {
        if active { return phaseLabel(model.phase) + "  ·  " + model.elapsed }
        if let row = selected {
            return "CH \(row.plan.channel)  ·  " + day.string(from:row.time)
        }
        return tr("Ready for your first test","等待首次测速")
    }
    var body: some View {
        VStack(spacing:12) {
            head
            VStack(spacing:11) {
                HStack(spacing:12) {
                    Text(active ? tr("Running test","正在测速") : tr("Test details","单轮详情")).font(.headline)
                    Text(focusTitle).lineLimit(1).monospacedDigit().foregroundStyle(.secondary)
                    if path != "—" {
                        Text(path).font(.caption.weight(.semibold)).foregroundStyle(path == "SSH" ? Color.orange : .secondary)
                            .help(path == "SSH" ? tr("Using SSH fallback. Encryption and process overhead can affect throughput.","直连预检失败，使用 SSH。加密和进程开销可能影响结果。") : tr("Direct LAN transfer","测速数据通过局域网直接发送"))
                    }
                    if active {
                        ProgressView().controlSize(.small)
                    } else if let row = selected {
                        if let problem = row.issue {
                            Text(problem).font(.callout).lineLimit(1).foregroundStyle(.orange).help(problem)
                        }
                        Button(tr("Diagnose","排障")) {
                            if let file = model.history.first(where:{ $0.info.id == row.id }) { model.diagnose(file); model.page = 4 }
                        }.buttonStyle(.link)
                        Button(tr("Replay","回看曲线")) {
                            if let file = model.history.first(where:{ $0.info.id == row.id }) {
                                model.open(file.url); model.page = 1
                            }
                        }.buttonStyle(.link)
                    }
                    Spacer()
                    Text(tr("Latency target","延迟目标")).font(.callout).foregroundStyle(.secondary)
                    Picker(tr("Latency target","延迟目标"),selection:$model.speedTarget) {
                        Text(Destination.gateway.name).tag(Destination.gateway)
                        Text(Destination.home.name).tag(Destination.home)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:185)
                }
                HStack(spacing:14) {
                    stage(0)
                    Divider()
                    stage(1)
                    Divider()
                    stage(2)
                }.frame(height:103)
            }.panel()
            overview
        }
    }
    private var head: some View {
        let radio = model.radio
        let block = model.speedBlock
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:18) {
                VStack(alignment:.leading,spacing:6) {
                    Text(tr("Selected AP","指定接入点")).font(.caption).foregroundStyle(.secondary)
                    Picker(tr("Test AP","指定 AP"),selection:Binding(get:{model.testMac},set:{ model.speedMac = $0; model.speedFocus = nil })) {
                        if model.speedChoices.isEmpty { Text(tr("Unknown","未识别")).tag("") }
                        ForEach(model.speedChoices,id:\.self) { mac in
                            Text((model.names[mac] ?? tr("Unnamed","未命名")) + " · " + mac.suffix(5)).tag(mac)
                        }
                    }.labelsHidden().frame(width:157).disabled(model.recording)
                }.help(model.testMac)
                Divider()
                VStack(alignment:.leading,spacing:5) {
                    Text(tr("Connected · ","实际连接  ·  ") + radio.ap(model.names)).foregroundStyle(.secondary).font(.callout)
                    HStack(alignment:.firstTextBaseline) {
                        Text("CH " + radio.ch).font(.system(size:22,weight:.semibold,design:.rounded))
                        Text((radio.width.map { "\($0) MHz" } ?? "—") + "  ·  " + (radio.rssi.map { "\($0) dBm" } ?? "—")).font(.callout)
                    }
                }.frame(minWidth:205,alignment:.leading).lineLimit(1)
                Divider()
                VStack(alignment:.leading,spacing:7) {
                    Button { model.showSettings() } label: {
                        Label(model.profile.transport.label + " · " + (model.profile.server.isEmpty ? tr("Set up server","设置节点") : model.profile.server),systemImage:"server.rack")
                    }.buttonStyle(.link).font(.headline)
                    Text(tr("\(model.profile.streams) streams · 40 probes · \(model.profile.seconds) s each way","\(model.profile.streams) 路并发 · 40 轮空闲 · 双向各 \(model.profile.seconds) 秒")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if active {
                    Button { model.stop() } label: {
                        Label(tr("Stop test","停止测速"),systemImage:"stop.fill").frame(minWidth:123)
                    }.buttonStyle(PrimaryButton(stop:true)).controlSize(.large).disabled(model.finishing)
                } else {
                    Button { model.beginSpeed() } label: {
                        Label(tr("Test channel","测当前信道"),systemImage:"speedometer").frame(minWidth:123)
                    }.buttonStyle(PrimaryButton()).controlSize(.large).disabled(block != nil)
                }
            }.frame(height:52)
            HStack(spacing:7) {
                Image(systemName:active ? "waveform.path.ecg" : block == nil ? "checkmark.circle.fill" : "info.circle")
                    .foregroundStyle(active ? Color.royal : block == nil ? .aqua : .orange)
                Text(active ? tr("Stay in place. The test stops if the AP, band, channel or width changes.",
                                 "保持位置不变。切换 AP、频段、信道或频宽将中止本轮。")
                     : block ?? tr("Uses LAN bandwidth. Change one setting in your AP controller, then repeat.",
                                   "会占用局域网带宽。请在控制器中修改一项配置后复测。"))
                if !active && radio.bssid == nil {
                    Button(tr("Location access","定位权限")) { model.allowAP() }.buttonStyle(.link)
                }
                if !active { Button(tr("Set up","测速设置")) { model.showSettings() }.buttonStyle(.link) }
                Spacer()
                Text(tr("340 ms interval","每 340 ms 探测一次")).foregroundStyle(.secondary)
            }.font(.callout).lineLimit(1)
        }.panel()
    }
    private var idleLimit: Int {
        model.run?.bench?.idleCount ?? selected?.plan.idleCount ?? pingRounds
    }
    private func stage(_ i:Int) -> some View {
        let phase = loads[i]
        let running = active && model.phase == phase
        let stats = active ? Stats(model.trace.rounds.filter { $0.phase == phase },target) : selected?.stats(target)[i] ?? Stats([Round](),target)
        let result = active ? model.trace.speed : selected?.speed
        let rate = i == 1 ? result?.down?.mbps : result?.up?.mbps
        let interim = i == 1 ? model.radio.rx : model.radio.tx
        let reading = i == 0 ? stats.avg : running ? interim : rate
        let name = [tr("Idle latency","空闲延迟"),tr("Download","下载"),tr("Upload","上传")][i]
        let tone: Color = [.royal,.aqua,.lilac][i]
        let extra = i == 0 ? tr("\(stats.count) / \(idleLimit) probes","\(stats.count) / \(idleLimit) 轮") : running ? tr("Interface traffic","接口实时流量") : (i == 1 ? "LAN → Mac" : "Mac → LAN")
        return VStack(alignment:.leading,spacing:6) {
            HStack(spacing:6) {
                Image(systemName:["timer","arrow.down.circle.fill","arrow.up.circle.fill"][i]).foregroundStyle(tone)
                Text(name).fontWeight(.medium)
                Spacer()
                Text(extra).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(format(reading,i == 0 ? 2 : 1)).font(.system(size:26,weight:.semibold,design:.rounded)).foregroundStyle(tone)
                Text(i == 0 ? tr("ms mean","ms 平均") : "Mbps").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Text(tr("Loss ","丢包 ") + pct(stats.loss)).font(.caption).foregroundStyle((stats.lost > 0 || stats.errors > 0) ? Color.orange : .secondary)
            }
            HStack {
                Text("P95 " + format(stats.p95,2))
                Spacer()
                Text(tr("Max ","最高 ") + format(stats.peak,1) + " ms")
                Spacer()
                Text(">20 ms  " + String(stats.over)).foregroundStyle(stats.over > 0 ? Color.orange : .secondary)
            }.font(.system(size:11)).foregroundStyle(.secondary)
            GeometryReader { proxy in
                Capsule().fill(Color.subtle).overlay(alignment:.leading) {
                    Capsule().fill(tone).frame(width:proxy.size.width * progress(i,running,rate,stats))
                }
            }.frame(height:4)
        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth:.infinity,alignment:.leading)
        .help(tr("\(stats.count) probes, \(stats.lost) timeouts, \(stats.errors) local errors","共 \(stats.count) 轮，超时 \(stats.lost) 次，本地错误 \(stats.errors) 次"))
    }
    private func progress(_ i:Int,_ running:Bool,_ rate:Double?,_ stats:Stats) -> Double {
        if i == 0 { return min(1,Double(stats.count)/Double(max(1,idleLimit))) }
        if rate != nil { return 1 }
        return running ? min(0.99,max(0,Date().timeIntervalSince(model.speedSince)/Double(model.run?.bench?.seconds ?? 8))) : 0
    }
    private var overview: some View {
        let done = Set(records.filter { $0.valid }.map { $0.plan.effectiveBand + " GHz · " + String($0.plan.channel) })
        let todo = done.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                Text(tr("Channel comparison","信道对比")).font(.headline)
                Text(tr("\(done.count) channels · \(records.filter { $0.valid }.count) valid runs","\(done.count) 个信道 · \(records.filter { $0.valid }.count) 轮有效")).foregroundStyle(.secondary).font(.callout)
                Spacer()
                Toggle(tr("Include incomplete","显示中止和异常"),isOn:$showAll).font(.callout)
                Button { model.exportSpeeds(rows) } label: { Label(tr("Export CSV","导出对比 CSV"),systemImage:"square.and.arrow.up") }.disabled(rows.isEmpty)
            }
            HStack(spacing:6) {
                Text("GHz · CH / MHz").frame(width:106,alignment:.leading)
                Text(tr("Start time","测试时间")).frame(width:105,alignment:.leading)
                Text(tr("Path","通道")).frame(width:49)
                ForEach(["dBm",tr("Down ↓","下载 ↓"),tr("Up ↑","上传 ↑"),tr("Idle avg","空闲均值"),tr("Idle P95","空闲 P95"),tr("Peak","峰值"),">20 ms",tr("Loss","丢包"),tr("Down P95","下载 P95"),tr("Up P95","上传 P95")],id:\.self) { v in
                    Text(v).frame(maxWidth:.infinity,alignment:.trailing)
                }
            }.padding(.horizontal,9).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
            Divider()
            if rows.isEmpty {
                VStack(spacing:6) {
                    Image(systemName:"chart.bar.xaxis").font(.title).foregroundStyle(Color.royal)
                    Text(tr("No complete tests for this AP","这个 AP 还没有有效测速")).font(.headline)
                    Text(tr("Completed results appear here by channel.","完成一轮后，结果将按实际信道排列。")).font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(rows) { r in
                            Button { model.speedFocus = r.id } label: { line(r) }
                                .buttonStyle(.plain).disabled(active)
                                .help(r.issue ?? tr("View idle and loaded latency and loss · ","选择查看三阶段延迟和丢包 · ") + r.plan.mac)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text(tr("Mbps and ms · Compare the same width, server and transport.","速度 Mbps · 延迟 ms · 固定频宽、节点和测速方式"))
                Spacer()
                if !todo.isEmpty { Text(tr("Tested  ","已测主信道  ") + todo.prefix(6).joined(separator:"  ") + (todo.count>6 ? "…" : "")) }
            }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(minHeight:183).panel()
    }
    private func line(_ row:SpeedRow) -> some View {
        let stats = row.stats(target), idle = stats[0]
        let sel = !active && row.id == selected?.id
        return HStack(spacing:6) {
            Text("\(row.plan.effectiveBand) · \(row.plan.channel) / \(row.plan.width)").fontWeight(.semibold).frame(width:106,alignment:.leading)
            Text(day.string(from:row.time)).font(.system(size:11)).frame(width:105,alignment:.leading)
            Text(row.speed.pathLabel).font(.system(size:11)).foregroundStyle(row.speed.transport == "SSH" ? Color.orange : .secondary).frame(width:49)
            if let issue = row.issue {
                Text(tr("Excluded · ","未计入 · ") + issue).foregroundStyle(.orange)
                Spacer()
            } else {
                field(format(row.signal,0))
                field(format(row.speed.down?.mbps),.aqua)
                field(format(row.speed.up?.mbps),.lilac)
                field(format(idle.avg,2))
                field(format(idle.p95,2),(idle.p95 ?? 0) >= 10 ? .orange : .primary)
                field(format(idle.peak))
                field(String(idle.over))
                field(pct(idle.loss),idle.lost > 0 ? .orange : .primary)
                field(format(stats[1].p95))
                field(format(stats[2].p95))
            }
        }.font(.system(size:12).monospacedDigit()).lineLimit(1).padding(.horizontal,9).frame(height:31)
            .background(sel ? Color.royal.opacity(0.12) : Color.subtle.opacity(0.4),in:RoundedRectangle(cornerRadius:7))
            .contentShape(Rectangle())
    }
    private func field(_ text:String,_ color:Color = .primary) -> some View {
        Text(text).minimumScaleFactor(0.75).foregroundStyle(color).frame(maxWidth:.infinity,alignment:.trailing)
    }
}
