import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Monitor {
    func diagnose(_ file: Archived) {
        let key = UUID()
        reportRequest = key
        diagnosticSelection = file.id
        diagnosticBusy = true
        diagnosticReport = nil
        DispatchQueue.global(qos:.userInitiated).async {
            let report = try? DiagnosticReport(Archive.load(file.url))
            DispatchQueue.main.async {
                guard self.reportRequest == key else { return }
                self.diagnosticReport = report
                self.diagnosticBusy = false
                if report == nil { self.errors = tr("Could not read this recording.","无法读取本条记录。") }
            }
        }
    }
    func exportReport(_ report: DiagnosticReport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"md") ?? .plainText]
        panel.nameFieldStringValue = "WalkFi-Diagnostics.md"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try report.markdown.write(to:url,atomically:true,encoding:.utf8) }
            catch { self.errors = error.localizedDescription }
        }
    }
}

extension FindingLevel {
    var color: Color {
        switch self {
        case .critical: return .red
        case .attention: return Color(nsColor:.systemOrange)
        case .information: return .royal
        case .good: return .aqua
        }
    }
    var symbol: String {
        switch self {
        case .critical: return "exclamationmark.triangle.fill"
        case .attention: return "exclamationmark.circle.fill"
        case .information: return "info.circle.fill"
        case .good: return "checkmark.circle.fill"
        }
    }
}

struct ReportView:View {
    @ObservedObject var model:Monitor
    var body:some View {
        VStack(spacing:12) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:4) {
                    Text(tr("AP diagnostics","AP 排障")).font(.title2.bold())
                    Text(tr("Findings from saved tests","基于已保存的实测记录")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let file = model.history.first(where:{$0.id == model.diagnosticSelection}) ?? model.history.first {
                    Picker("",selection:Binding(get:{file.id},set:{ id in
                        if let item = model.history.first(where:{$0.id == id}) { model.diagnose(item) }
                    })) {
                        ForEach(model.history) { item in
                            Text(day.string(from:item.info.start) + "   " + item.info.title).tag(item.id)
                        }
                    }.frame(maxWidth:330).labelsHidden().lineLimit(1)
                    Button { model.open(file.url); model.page = 1 } label: { Label(tr("Replay","回看"),systemImage:"waveform.path.ecg") }
                }
                Button {
                    model.returnToDiagnostics = true
                    model.page = 0
                    model.setLoad(loads[0])
                    model.start(fixed:true)
                } label: { Label(tr("Run 40 probes","定点 40 轮"),systemImage:"play.fill") }
                    .buttonStyle(PrimaryButton()).controlSize(.large).disabled(!model.canStart)
                    .help(model.recording ? tr("Recording in progress","正在记录") : model.apiStatus)
            }.panel()
            if model.diagnosticBusy {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if let report = model.diagnosticReport {
                reportBody(report)
            } else {
                VStack(alignment:.leading,spacing:20) {
                    Spacer()
                    Text(tr("Start with an idle baseline","先测一次空闲基线")).font(.system(size:25,weight:.semibold,design:.rounded))
                    Text(tr("Compare one setting at a time. WalkFi records actual channel, signal, handoffs and round-trip times.",
                            "每次只改一项配置。WalkFi 同步记录实际信道、信号强度、切换和往返延迟。")).foregroundStyle(.secondary)
                    HStack(alignment:.top,spacing:16) {
                        step("01","antenna.radiowaves.left.and.right",tr("Verify the AP","确认接入点"),tr("Allow BSSID access, name the connected AP and choose a fixed test point.","授权读取 BSSID，命名当前 AP，选定一个固定测点。"),tr("AP settings","配置核对")) { model.page = 5 }
                        step("02","waveform.path.ecg",tr("Check idle latency","检查空闲延迟"),tr("Pause transfers. Probe your router and optionally a wired host for about 14 seconds.","暂停大流量传输。探测路由器和可选的有线节点，约 14 秒。"),tr("Probe settings","探测设置")) { model.showSettings() }
                        step("03","speedometer",tr("Compare under load","验证满载表现"),tr("Use a wired server to measure both directions. Change one AP setting and repeat.","使用有线节点测试上下行。只修改一项 AP 设置后复测。"),tr("Speed test","信道测速")) { model.page = 3 }
                    }
                    Label(model.apiStatus,systemImage:model.canStart ? "checkmark.circle.fill":"info.circle")
                        .foregroundStyle(model.canStart ? Color.aqua : .orange).font(.callout)
                    Spacer()
                }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading).panel()
            }
        }
    }
    private func step(_ n:String,_ icon:String,_ title:String,_ help:String,_ button:String,action:@escaping()->Void) -> some View {
        VStack(alignment:.leading,spacing:11) {
            HStack { Image(systemName:icon).font(.title2); Spacer(); Text(n).font(.headline.monospacedDigit()) }.foregroundStyle(Color.royal)
            Text(title).font(.headline)
            Text(help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:2)
            Button(button,action:action).buttonStyle(.link)
        }.padding(18).frame(maxWidth:.infinity,minHeight:170,maxHeight:191,alignment:.leading).background(Color.royal.opacity(0.055),in:RoundedRectangle(cornerRadius:13))
    }
    private func reportBody(_ r:DiagnosticReport) -> some View {
        let problems = r.findings.filter { $0.level == .attention || $0.level == .critical }.count
        let idle = r.idle
        return VStack(spacing:12) {
            HStack(spacing:17) {
                Metric(title:tr("Idle P95","空闲 P95"),value:format(idle.p95,2),unit:"ms",sub:tr("Mean ","平均 ") + format(idle.avg,2) + " ms",accent:.royal)
                Divider()
                Metric(title:tr("Idle loss / failure","空闲丢包 / 失败"),value:pct(r.loss),unit:"",sub:tr("\(idle.lost) timeouts · \(idle.errors) errors","超时 \(idle.lost) 次 · 错误 \(idle.errors) 次"),accent:(r.loss ?? 0) > 0 ? .red : .primary)
                Divider()
                Metric(title:tr("Median signal","信号中位数"),value:r.signal.map(String.init) ?? "—",unit:"dBm",sub:tr("BSSIDs \(r.apCount) · Roams \(r.roams)","\(r.apCount) 个 BSSID · \(r.roams) 次切换"),accent:.aqua)
                Divider()
                Metric(title:tr("Download","下载"),value:format(r.down),unit:"Mbps",sub:"P95  " + format(r.downP95) + " ms",accent:.aqua)
                Divider()
                Metric(title:tr("Upload","上传"),value:format(r.up),unit:"Mbps",sub:"P95  " + format(r.upP95) + " ms",accent:.lilac)
            }.frame(height:67).panel()
            HStack(alignment:.top,spacing:12) {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Text(tr("Findings","排障建议")).font(.headline)
                        if problems > 0 {
                            Text(tr("\(problems) to check","\(problems) 项待核对")).font(.caption.weight(.medium)).foregroundStyle(.orange)
                        }
                        Spacer()
                        Button { model.exportReport(r) } label: { Label(tr("Export anonymous report","导出匿名报告"),systemImage:"square.and.arrow.up") }
                        .help(tr("Excludes network names, addresses, aliases, timestamps and notes.","不含网络名、地址、别名、时间戳及备注。"))
                    }
                    Divider()
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:10) {
                            ForEach(r.findings) { f in
                                HStack(alignment:.top,spacing:11) {
                                    Image(systemName:f.level.symbol).font(.system(size:16,weight:.medium)).foregroundStyle(f.level.color)
                                        .frame(width:30,height:30).background(f.level.color.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
                                    VStack(alignment:.leading,spacing:6) {
                                        Text(f.title).font(.system(size:14,weight:.semibold))
                                        Text(f.evidence).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                        Text(f.action).font(.callout).lineSpacing(2)
                                    }.fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                                    Spacer(minLength:4)
                                }.padding(.vertical,4)
                                Divider()
                            }
                        }
                    }.id(r.id)
                    if let row = model.speedRows.first(where:{$0.id == r.id}),row.valid {
                        BeforeAfter(current:row,choices:row.references(in:model.speedRows)).id(r.id)
                    }
                }.panel()
                VStack(alignment:.leading,spacing:13) {
                    Text(tr("Test context","测试条件")).font(.headline)
                    if let radio = r.context {
                        fact(tr("Last AP","末次连接"),radio.ap(model.names))
                        fact(tr("Radio","无线配置"),"CH " + radio.ch + " · " + radio.spectrum)
                    }
                    fact(tr("Target","延迟目标"),r.target?.name ?? "—")
                    fact(tr("Idle probes","空闲探测"),String(idle.count))
                    fact(tr("Idle >20 ms","空闲 >20 ms"),pct(idle.overRate))
                    fact(tr("Disconnects","连接中断"),String(r.drops))
                    Divider()
                    Text(tr("Verify a change","验证配置改动")).font(.headline)
                    Text(tr("Keep the AP, position, target and width fixed. Change one setting, repeat, then restore the original for a control.",
                            "保持接入点、位置、目标和频宽一致。单独调整一个变量复测，再恢复原配置对照。"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    HStack {
                        Button(tr("AP plan","配置核对")) { model.page = 5 }
                        Button(tr("Compare","对比记录")) { model.page = 2 }
                    }
                    Spacer(minLength:0)
                }.frame(width:254,alignment:.leading).panel()
            }
        }
    }
    private func fact(_ label:String,_ value:String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(minLength:5); Text(value).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75) }.font(.callout)
    }
}
