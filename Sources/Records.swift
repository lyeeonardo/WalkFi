import AppKit
import SwiftUI

struct Blank: View {
    var icon: String
    var title: String
    var detail: String
    var body: some View {
        VStack(spacing:12) {
            Image(systemName:icon).font(.system(size:34,weight:.light)).foregroundStyle(Color.royal)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).panel()
    }
}
struct Replay: View {
    @ObservedObject var model: Monitor
    var body: some View {
        if model.history.isEmpty {
            Blank(icon:"clock.arrow.circlepath",title:tr("No recordings yet","还没有已保存的走测"),detail:tr("Start a survey in Live to replay it here or export a CSV.","在实时页开始走测，结束后可在这里回看曲线和导出 CSV。"))
        } else {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text(tr("Recordings","本机记录")).font(.headline)
                        Spacer()
                        Button { NSWorkspace.shared.open(model.store.root) } label: { Image(systemName:"folder") }.help(tr("Open recordings folder","打开记录目录"))
                    }
                    ScrollView {
                        LazyVStack(spacing:5) {
                            ForEach(model.history) { file in
                                Button { model.open(file.url) } label: {
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(file.info.title).fontWeight(.medium).lineLimit(1)
                                        Text(day.string(from:file.info.start)).font(.system(size:11).monospacedDigit()).foregroundStyle(.secondary)
                                    }.padding(9).frame(maxWidth:.infinity,alignment:.leading).background(file.id == model.selected?.info.id ? Color.royal.opacity(0.13) : Color.subtle,in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.frame(width:145).panel(12)
                if model.loading {
                    ProgressView().frame(maxWidth:.infinity)
                } else if let s = model.selected {
                    VStack(spacing:12) {
                        HStack {
                            Text(s.info.title).font(.headline).lineLimit(1)
                            Text(duration(s.elapsed) + tr("  ·  \(s.trace.rounds.count) rounds  ·  \(Int(s.info.interval*1000)) ms","  ·  \(s.trace.rounds.count) 轮  ·  \(Int(s.info.interval*1000)) ms")).font(.callout).foregroundStyle(.secondary)
                            if s.end == nil || s.skipped > 0 { Text(tr("Incomplete","记录不完整")).foregroundStyle(.orange) }
                            if let b = s.info.bench {
                                Button(tr("Speed test","测速详情")) { model.speedMac = b.mac; model.speedFocus = s.info.id; model.page = 3 }.buttonStyle(.link).disabled(model.recording)
                            }
                            Spacer()
                            Button(tr("Diagnose","排障")) {
                                if let file = model.history.first(where:{$0.id == s.info.id}) {
                                    model.diagnose(file); model.page = 4
                                }
                            }
                            Button { model.export(s) } label: { Label(tr("Export CSV","导出 CSV"),systemImage:"square.and.arrow.up") }
                        }.panel(12)
                        Plot(trace:s.trace,targets:s.info.targets,names:model.names,history:true,initial:s.info.start).id(s.info.id)
                        StatsPanel(rounds:s.trace.rounds[...],targets:s.info.targets,title:tr("All probes","全程统计"))
                    }
                    EventList(marks:s.trace.marks,names:model.names).frame(width:213)
                } else { Blank(icon:"waveform.path.ecg",title:tr("Select a recording","选择一条记录"),detail:tr("Choose a session from the left.","左侧按时间排列")) }
            }.onAppear { if model.selected == nil,let file = model.history.first { model.open(file.url) } }
        }
    }
}
struct Comparison: View {
    @ObservedObject var model: Monitor
    @State private var location = tr("All points","全部位置")
    @State private var onlyIdle = false
    var body: some View {
        let rows = model.summaries.filter { (location == tr("All points","全部位置") || $0.key.room == location) && (!onlyIdle || $0.key.phase == loads[0]) }
        VStack(spacing:12) {
            HStack(spacing:14) {
                Text(tr("Compare sessions","定点与走测对比")).font(.headline)
                Spacer()
                Picker("",selection:$model.compareCount) {
                    Text(tr("Last 10","最近 10 次")).tag(10); Text(tr("Last 30","最近 30 次")).tag(30); Text(tr("All sessions","全部记录")).tag(Int.max)
                }.labelsHidden().frame(width:116)
                Picker("",selection:$model.compareTarget) {
                    ForEach(Destination.allCases) { d in Text(d.name).tag(d) }
                }.labelsHidden().frame(width:109)
                Picker("",selection:$location) {
                    ForEach([tr("All points","全部位置")] + Array(Set(model.rooms + model.summaries.map { $0.key.room } + [transit])).sorted(),id:\.self) { Text(namedLocation($0)).tag($0) }
                }.labelsHidden().frame(width:109)
                Toggle(tr("Idle only","只看空闲"),isOn:$onlyIdle)
            }.panel()
            if model.comparing { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
            else if rows.isEmpty { Blank(icon:"chart.bar.xaxis",title:tr("No matching samples","当前条件下没有数据"),detail:tr("Choose a point and target to compare channels, P95 and loss.","选中同一位置和目标，比较各次测试的信道、P95 和丢包率。")) }
            else {
                VStack(alignment:.leading,spacing:9) {
                    HStack(spacing:5) {
                        Text(tr("Test · Start","测试 · 开始时间")).frame(width:128,alignment:.leading)
                        Text(tr("Point / load","位置 / 负载")).frame(width:76,alignment:.leading)
                        Text(tr("Actual AP","实际 AP")).frame(width:88,alignment:.leading)
                        Text(tr("CH / MHz","信道 / MHz")).frame(width:71,alignment:.leading)
                        ForEach([tr("Count","轮次"),"dBm",tr("Mean","平均"),"P95",tr("Max","最大"),">20 ms",tr("Loss¹","丢包¹"),tr("Errors","错误"),"↓ Mbps","↑ Mbps"],id:\.self) { s in
                            Text(s).frame(maxWidth:.infinity,alignment:.trailing)
                        }
                    }.font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                    Divider()
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(rows) { row in
                                Button {
                                    if let file = model.history.first(where:{$0.id == row.info.id}) { model.open(file.url); model.page = 1 }
                                } label: {
                                    compareRow(row).padding(.vertical,9).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                    Text(tr("¹ ICMP timeouts or TCP connection failures. Latency in ms. Rates include background traffic. Click any row to replay.","¹ ICMP 仅统计超时，TCP 显示建连失败率。延迟单位为 ms，流量取 Wi-Fi 接口均值，包含后台流量。点击一行查看原始曲线。")).font(.caption).foregroundStyle(.secondary)
                }.panel()
            }
            HStack(spacing:15) {
                Text(tr("Idle LAN reference","局域网空闲参考")).fontWeight(.semibold)
                Text(tr("Mean < 5 ms","平均 < 5 ms")).foregroundStyle(Color.aqua)
                Text("P95 < 10 ms").foregroundStyle(Color.aqua)
                Text(tr("Loss 0%","丢包 0%")).foregroundStyle(Color.aqua)
                Spacer()
                Text(tr("Keep client, position and target fixed. Change one setting at a time.","一次只调整一个变量，固定终端、测点与目标。")).foregroundStyle(.secondary)
            }.font(.system(size:12)).panel()
        }.onAppear { model.compare() }.onChange(of:model.compareTarget) { _ in model.compare() }.onChange(of:model.compareCount) { _ in model.compare() }
    }
    func compareRow(_ row: Summary) -> some View {
        let k = row.key, s = row.stats
        let id = k.mac.isEmpty ? tr("Unknown","未识别") : String(k.mac.suffix(8))
        let grade = model.compareTarget == .gateway && k.phase == loads[0]
        let loss = model.compareTarget == .media ? s.failure : s.loss
        return HStack(spacing:5) {
            pair(row.info.title,day.string(from:row.info.start),128)
            pair(namedLocation(k.room),phaseLabel(k.phase),76)
            pair(model.names[k.mac] ?? id,model.names[k.mac] == nil ? (k.mac.isEmpty ? tr("No BSSID","BSSID 缺失") : tr("Unnamed","未命名")) : id,88).help(k.mac)
            pair(k.channel + " / " + (k.width == 0 ? "—" : String(k.width)),k.band + " GHz",71)
            val("\(s.count)")
            val(format(row.rssi,0))
            val(format(s.avg,2),score(s.avg,5,grade))
            val(format(s.p95,2),score(s.p95,10,grade))
            val(format(s.peak,1))
            val(pct(s.overRate),(s.overRate ?? 0)>0 ? .orange : .primary)
            val(pct(loss),(loss ?? 0)>0 ? .red : .primary)
            val("\(s.errors)",s.errors>0 ? .red : .secondary)
            val(format(row.rx))
            val(format(row.tx))
        }.font(.system(size:12).monospacedDigit()).lineLimit(1)
    }
    func score(_ v: Double?,_ limit: Double,_ enabled: Bool) -> Color {
        guard enabled, let x = v else { return .primary }
        return x < limit ? .aqua : .orange
    }
    func pair(_ a:String,_ b:String,_ width:CGFloat) -> some View {
        VStack(alignment:.leading,spacing:2) {
            Text(a).fontWeight(.medium).truncationMode(.middle)
            Text(b).font(.system(size:10)).foregroundStyle(.secondary)
        }.frame(width:width,alignment:.leading)
    }
    func val(_ v:String,_ color:Color = .primary) -> some View {
        Text(v).foregroundStyle(color).minimumScaleFactor(0.7).frame(maxWidth:.infinity,alignment:.trailing)
    }
}
