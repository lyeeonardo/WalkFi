import SwiftUI
import AppKit

struct Metric: View {
    let title: String
    let value: String
    let unit: String
    let sub: String
    var accent: Color = .primary
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
            HStack(alignment:.firstTextBaseline,spacing:4) {
                Text(value).font(.system(size:25,weight:.semibold,design:.rounded)).monospacedDigit().foregroundStyle(accent)
                Text(unit).font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
            }.minimumScaleFactor(0.65)
            Text(sub).foregroundStyle(.secondary).font(.system(size:11)).monospacedDigit().minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity,alignment:.leading).lineLimit(1)
    }
}
struct SignalHeader: View {
    @ObservedObject var model: Monitor
    @State private var mapping: String?
    @State private var showing = false
    var body: some View {
        let r = model.radio
        let title = r.ap(model.names)
        let group = r.group.isEmpty ? tr("Primary channel","当前主信道") : tr("80 MHz · ","80 MHz 组 ") + r.group
        let mismatch = r.bssid.flatMap { model.expected[$0] }?.matches(r) == false
        HStack(spacing:16) {
            VStack(alignment:.leading,spacing:6) {
                HStack(spacing:6) {
                    Image(systemName:r.state == .up ? "wifi":"wifi.slash").foregroundStyle(r.state == .up ? Color.aqua : .secondary)
                    Text(r.name).font(.system(size:16,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                }
                if let mac = r.bssid {
                    HStack(spacing:5) {
                        Text("AP").font(.caption).foregroundStyle(.secondary)
                        Text(title).fontWeight(.semibold).lineLimit(1)
                        Button(tr("Name","命名")) { mapping = mac; showing = true }.buttonStyle(.link).font(.caption)
                            .popover(isPresented:$showing) {
                                if let id = mapping { AliasPicker(model:model,mac:id,showing:$showing) }
                            }
                    }
                    Text(mac).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                } else {
                    Button(model.locationBlocked ? tr("Location settings","打开定位服务设置") : tr("Identify AP","授权识别接入点")) { model.allowAP() }.buttonStyle(.link).font(.callout)
                    Text(tr("Location access for BSSID","定位权限用于读取 BSSID")).font(.caption).foregroundStyle(.secondary)
                }
            }.frame(width:177,alignment:.leading)
            Divider()
            Metric(title:tr("Signal · RSSI","信号强度  RSSI"),value:r.rssi.map(String.init) ?? "—",unit:"dBm",sub:tr("Noise  ","噪声  ") + (r.noise.map(String.init) ?? "—") + " dBm",accent:.aqua)
            Divider()
            Metric(title:group,value:r.ch,unit:"CH",sub:r.spectrum.isEmpty ? tr("Waiting for channel","等待信道") : r.spectrum,accent:mismatch ? .orange : .primary)
                .help(mismatch ? tr("Differs from AP plan. Check channel and width.","实际配置和本地计划不同，请在配置核对页检查") : tr("Primary channel, band and width","实际主信道、频段和频宽"))
            Divider()
            Metric(title:tr("TX link rate","发送协商速率"),value:format(r.rate,0),unit:"Mbps",sub:r.iface.isEmpty ? tr("Waiting for interface","等待接口") : r.iface + " · " + (model.connectedEvents ? tr("Events + polling","事件 + 定时采样") : tr("Polling","定时采样")))
            Divider()
            Metric(title:tr("Interface traffic","接口实时流量"),value:"↓ " + format(r.rx),unit:"Mbps",sub:"↑ " + format(r.tx) + tr(" Mbps  · All traffic"," Mbps  · 全部流量"),accent:.royal)
                .help(tr("Estimated from Wi-Fi counters, including background traffic. Speed test results use receiver bytes.","根据 Wi-Fi 接口字节计数估算，包含后台流量。「信道测速」的最终结果按接收端数据量单独计算。"))
        }.frame(height:72).panel()
    }
}
struct AliasPicker: View {
    @ObservedObject var model: Monitor
    let mac: String
    @Binding var showing: Bool
    @State var custom = ""
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text(tr("Name this BSSID","为此 BSSID 命名")).font(.headline)
            Text(mac).font(.callout.monospaced()).textSelection(.enabled)
            Text(tr("Verify this BSSID in your controller. Position and channel do not uniquely identify an AP.","先在 AP 管理页核对地址。房间和信道无法唯一确定接入点。")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            ForEach(model.rooms,id:\.self) { name in
                Button { save(name) } label: {
                    HStack { Text(name); Spacer(); if model.names[mac] == name { Image(systemName:"checkmark") } }
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider()
            HStack { TextField(tr("Custom name","自定义名称"),text:$custom).onSubmit { save(custom) }; Button(tr("Save","确认")) { save(custom) }.disabled(custom.isEmpty) }
            if model.names[mac] != nil { Button(tr("Remove name","取消这个绑定")) { model.names.removeValue(forKey:mac); showing = false }.buttonStyle(.link) }
        }.padding(16).frame(width:250)
    }
    func save(_ v: String) {
        let s = String(v.trimmingCharacters(in:.whitespacesAndNewlines).prefix(30))
        if !s.isEmpty { model.names[mac] = s; showing = false }
    }
}
struct EventList: View {
    let marks: [Mark]
    let names: [String:String]
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(tr("Event log","事件记录")).font(.headline)
                Spacer()
                Text(tr("\(marks.count) events","\(marks.count) 条")).font(.caption).foregroundStyle(.secondary)
            }
            if marks.isEmpty {
                Text(tr("Handoffs, disconnects and notes appear here.","切换、断线和手动标记会显示在这里。")).foregroundStyle(.secondary).font(.callout).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center)
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:9) {
                        ForEach(marks.reversed()) { e in
                            HStack(alignment:.top,spacing:8) {
                                Image(systemName:e.kind.icon).font(.system(size:11,weight:.semibold))
                                    .foregroundStyle(e.kind.color).frame(width:23,height:23)
                                    .background(e.kind.color.opacity(0.1),in:Circle())
                                VStack(alignment:.leading,spacing:2) {
                                    HStack {
                                        Text(e.kind.title).font(.system(size:12,weight:.medium)); Spacer()
                                        Text(accurate.string(from:e.time)).font(.system(size:10,design:.monospaced)).foregroundStyle(.secondary)
                                    }
                                    Text(e.label(names)).font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                }
                            }.help([e.oldID,e.newID].compactMap{$0}.joined(separator:" → "))
                        }
                    }
                }
            }
        }.frame(minHeight:84).panel()
    }
}
struct StatsPanel: View {
    let rounds: ArraySlice<Round>
    let targets: [Destination]
    let title: String
    var body: some View {
        let both = rounds.filter{ $0.result(.gateway)?.ms != nil && $0.result(.home)?.ms != nil }
        let spikes = both.filter{ ($0.result(.gateway)?.ms ?? 0) > 20 && ($0.result(.home)?.ms ?? 0) > 20 }.count
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(title).font(.headline)
                Text("·  ms").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if targets.contains(.gateway) && targets.contains(.home) {
                    Text(tr("Both >20 ms   \(spikes) / \(both.count)","路由与节点同时 >20 ms   \(spikes) / \(both.count)")).font(.system(size:11,weight:.medium)).foregroundStyle(spikes > 0 ? Color.orange : .secondary)
                        .help(tr("Only rounds with replies from both targets","分母为两个目标均有回复的轮次"))
                }
            }
            HStack(spacing:0) {
                Text(tr("Target","目标")).frame(width:92,alignment:.leading)
                ForEach([tr("Latest","本轮"),tr("Mean","平均"),"P95",tr("Max","最大"),">20 ms",tr("Loss / fail","丢包 / 失败"),tr("Errors","错误")],id:\.self) { h in
                    Text(h).frame(maxWidth:.infinity,alignment:.trailing)
                }
            }.font(.caption).foregroundStyle(.secondary)
            Divider()
            ForEach(targets) { d in
                let stats = Stats(rounds,d)
                let last = rounds.last?.result(d)
                let recent = last?.ms.map{format($0,2)} ?? (last?.timeout == true ? tr("Timeout","超时") : last?.error ?? "—")
                let loss = d != .media ? stats.loss : stats.failure
                HStack(spacing:0) {
                    Legend(name:d.name,color:d.color).frame(width:92,alignment:.leading)
                    col(recent,last?.error == nil ? .primary : .red)
                    col(format(stats.avg,2), d == .gateway ? grade(stats.avg,5) : .primary)
                    col(format(stats.p95,2), d == .gateway ? grade(stats.p95,10) : .primary)
                    col(format(stats.peak,2))
                    col(pct(stats.overRate),(stats.overRate ?? 0)>0 ? .orange : .primary)
                    col(pct(loss),(loss ?? 0)>0 ? .red : .primary)
                    col("\(stats.errors)",stats.errors>0 ? .red : .secondary)
                }.font(.system(size:12).monospacedDigit()).frame(height:17)
                .help(d.name + " · " + (d != .media ? tr("ICMP timeout rate","ICMP 超时比例") : tr("TCP failure rate","TCP 失败比例")) + tr(" · \(stats.count) probes · \(stats.lost) timeouts · \(stats.errors) errors"," · \(stats.count) 轮 · \(stats.lost) 次超时 · \(stats.errors) 次错误"))
            }
            if targets.isEmpty { Text(tr("Select a target in Settings.","在探测设置中至少选择一个目标。")).font(.caption) }
            if let p = rounds.last?.pings.first(where: { $0.result.error != nil && !$0.result.timeout }) {
                Text(p.target.name + " · " + (p.result.error ?? "") + tr(" · Check LAN permission, connectivity and target service.","，请检查本地网络权限、连接和目标服务。")).font(.caption).foregroundStyle(.orange).lineLimit(1)
            }
        }.panel()
    }
    func grade(_ x:Double?, _ goal:Double) -> Color { x.map {$0 < goal ? Color.aqua : .orange} ?? .secondary }
    func col(_ text:String,_ c: Color = .primary) -> some View {
        Text(text).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(c).frame(maxWidth:.infinity,alignment:.trailing)
    }
}
struct Controls: View {
    @ObservedObject var model: Monitor
    @Binding var settings: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            HStack {
                Text(tr("Position","走测位置")).font(.headline)
                Spacer()
                Text("⌘1 – ⌘6").font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6) {
                ForEach(Array((model.rooms+[transit]).enumerated()),id:\.offset) { i,value in
                    let active = model.room == value
                    Button { model.locate(value) } label: {
                        Text(namedLocation(value)).lineLimit(1).minimumScaleFactor(0.7).font(.system(size:12,weight:.semibold)).frame(maxWidth:.infinity).frame(height:30)
                            .foregroundStyle(active ? Color.white : .primary)
                            .background(active ? Color.royal : Color.subtle,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character(String(i+1))),modifiers:.command)
                }
            }
            .disabled(model.isSpeed)
            if model.isSpeed {
                Button(tr("Speed test · ","信道测速 · ") + phaseLabel(model.phase) + "  ›") { model.page = 3 }.buttonStyle(.link)
            } else {
            HStack(spacing:8) {
                Text(tr("Load","负载")).font(.callout).foregroundStyle(.secondary)
                Picker("",selection:Binding(get:{model.phase},set:{model.setLoad($0)})) {
                    ForEach(loads,id:\.self) { Text(phaseLabel($0)).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }.help(tr("Label the current load. Use Speed test to generate traffic.","记录当前负载类型。使用「信道测速」自动测试吞吐。"))
            }
            HStack {
                TextField(tr("Note, e.g. by window","备注，如沙发靠窗"),text:$model.note).textFieldStyle(.roundedBorder).onSubmit { model.makeNote() }
                Button { model.makeNote() } label: { Image(systemName:"flag.fill") }.help(tr("Add a timestamped note","在时间线上插旗并加入备注"))
            }
            Divider()
            HStack {
                Button { settings = true } label: { Label(tr("Settings","探测设置"),systemImage:"slider.horizontal.3") }.buttonStyle(.link)
                Spacer()
                Text("\(model.run?.targets.count ?? model.targets.count) × \(model.run?.interval == 0.34 || (model.run == nil && !model.slowPing) ? 340 : 1000) ms").font(.caption).foregroundStyle(.secondary)
            }
            if let run = model.run {
                HStack {
                    Text(run.title).lineLimit(1)
                    Spacer()
                    Text(run.fixed ? "\(model.sent) / \(pingRounds)" : tr("\(model.sent) rounds","\(model.sent) 轮")).monospacedDigit()
                }.font(.callout)
                Button { model.stop() } label: {
                    Label(model.finishing ? tr("Waiting for replies…","等待最后的回复…") : tr("Stop and save","结束并保存"),systemImage:"stop.fill").frame(maxWidth:.infinity)
                }.buttonStyle(PrimaryButton(stop:true)).controlSize(.large).disabled(model.finishing)
            } else {
                TextField(tr("Session title (optional)","测试名称（可选）"),text:$model.title).textFieldStyle(.roundedBorder)
                HStack(spacing:8) {
                    Button { model.start(fixed:false) } label: { Label(tr("Survey","开始走测"),systemImage:"play.fill").frame(maxWidth:.infinity) }.buttonStyle(PrimaryButton())
                    Button { model.start(fixed:true) } label: { Text(tr("\(pingRounds) probes","定点 \(pingRounds) 轮")).frame(maxWidth:.infinity) }.help(tr("Every 340 ms. Saves after \(pingRounds) rounds.","每 340 ms 一轮，到 \(pingRounds) 轮自动保存"))
                }.controlSize(.large).disabled(!model.canStart)
                if !model.canStart { Text(model.apiStatus).font(.caption).foregroundStyle(.orange) }
            }
        }.panel()
    }
}
struct Dashboard: View {
    @ObservedObject var model: Monitor
    @Binding var settings: Bool
    var body: some View {
        let targets = model.run?.targets ?? model.lastRun?.info.targets ?? model.ordered
        VStack(spacing:12) {
            SignalHeader(model:model)
            HStack(alignment:.top,spacing:12) {
                VStack(spacing:12) {
                    Plot(trace:model.trace,targets:targets,names:model.names)
                    StatsPanel(rounds:model.trace.rounds.suffix(pingRounds),targets:targets,title:tr("Last \(min(pingRounds, model.trace.rounds.count))","最近 \(min(pingRounds, model.trace.rounds.count)) 轮"))
                }
                VStack(spacing:12) {
                    Controls(model:model,settings:$settings)
                    EventList(marks:model.trace.marks,names:model.names)
                }.frame(width:300)
            }
        }
    }
}
