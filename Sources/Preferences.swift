import SwiftUI

struct Preferences: View {
    @ObservedObject var model:Monitor
    @Environment(\.dismiss) var dismiss
    @State private var draft:Profile
    @State private var page:Int
    init(model: Monitor) {
        self.model = model
        _draft = State(initialValue:model.profile)
        _page = State(initialValue:model.page == 3 ? 1 : 0)
    }
    private var clean:Profile {
        var p = draft
        p.tidy()
        return p
    }
    private var problem:String? {
        if !clean.locationsValid { return tr("Provide five different point names.","请为五个测点设置不同的名称。") }
        if let issue = clean.validate(router:model.detectedRouter) { return issue }
        if !clean.server.isEmpty && !Echo.validIP(clean.server) { return tr("Check the wired server IPv4 address.","请检查有线节点 IPv4 地址。") }
        if clean.transport == .ssh && !clean.sshAlias.isEmpty && !Profile.validSSH(clean.sshAlias) {
            return tr("Enter a host alias or user@host without spaces.","填写 SSH 别名或 user@host，不能包含空格。")
        }
        if clean.transport == .iperf && UInt16(clean.iperfPort) ?? 0 == 0 { return tr("Check the iPerf3 port.","请检查 iPerf3 端口。") }
        return nil
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(tr("Settings","设置")).font(.title2.bold())
                Spacer()
                Button(tr("Cancel","取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save","保存")) { model.saveSettings(clean); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(problem != nil || model.recording)
            }
            Picker("",selection:$page) {
                Text(tr("Probes","探测目标")).tag(0)
                Text(tr("Speed test","信道测速")).tag(1)
                Text(tr("Survey & privacy","测点与隐私")).tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            Group {
                if page == 0 { probes }
                else if page == 1 { speed }
                else { locations }
            }.frame(maxWidth:.infinity,minHeight:375,alignment:.topLeading).disabled(model.recording)
            if model.recording { Text(tr("Stop the recording to edit settings.","请先结束本次记录再修改设置。")).foregroundStyle(.orange) }
            else if let issue = problem { Label(issue,systemImage:"exclamationmark.circle").foregroundStyle(.orange) }
            else { Label(tr("Settings and recordings stay on this Mac.","设置和记录仅保存在本机。"),systemImage:"lock").foregroundStyle(.secondary).font(.callout) }
        }.padding(22).frame(width:585).background(Color.ground)
    }
    func field(_ d:Destination) -> Binding<String> {
        switch d {
        case .gateway: return $draft.gateway
        case .home: return $draft.server
        case .lab: return $draft.auxiliary
        case .wan: return $draft.remote
        case .media: return $draft.service
        }
    }
    private var probes:some View {
        VStack(alignment:.leading,spacing:13) {
            VStack(alignment:.leading,spacing:11) {
                ForEach(Destination.allCases) { d in
                    HStack {
                        Toggle(isOn:Binding(get:{draft.enabled.contains(d)},set:{ yes in
                            if yes { draft.enabled.insert(d) } else { draft.enabled.remove(d) }
                        })) { Legend(name:d.name,color:d.color) }.frame(width:125,alignment:.leading)
                        TextField(d == .gateway ? tr("Auto ","自动 ") + model.detectedRouter : "IPv4",text:field(d))
                            .textFieldStyle(.roundedBorder).frame(width:202).monospacedDigit()
                        Spacer()
                        if d == .media {
                            Text("TCP")
                            TextField(tr("Port","端口"),text:$draft.servicePort).textFieldStyle(.roundedBorder).frame(width:65)
                        } else { Text("ICMP").foregroundStyle(.secondary) }
                    }.frame(height:26)
                }
            }.panel()
            Text(tr("Leave Router blank to follow Wi-Fi automatically. Only checked targets are probed on a survey. Speed tests use the router and LAN server.",
                    "路由器留空可自动跟随 Wi-Fi 网关。走测只探测勾选的目标，测速固定探测路由器和有线节点。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    Text(tr("Survey interval","走测间隔"))
                    Picker("",selection:$draft.slowPing) { Text("340 ms").tag(false); Text("1 s").tag(true) }.labelsHidden().pickerStyle(.segmented).frame(width:132)
                    Spacer()
                    Text(tr("Wi-Fi polling","Wi-Fi 采样"))
                    Picker("",selection:$draft.fast) { Text("1 s").tag(false); Text("0.5 s").tag(true) }.labelsHidden().pickerStyle(.segmented).frame(width:115)
                }
                Text(tr("A baseline runs 40 rounds at 340 ms. Timeout per target is 1 s.",
                        "定点测试固定为 40 轮，每 340 ms 一轮，每个目标超时为 1 秒。")).font(.callout).foregroundStyle(.secondary)
            }.panel()
        }
    }
    private var speed:some View {
        VStack(alignment:.leading,spacing:13) {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text(tr("Transport","测速方式"))
                    Picker("",selection:$draft.transport) {
                        ForEach(TransportChoice.allCases,id:\.self) { t in Text(t.label).tag(t) }
                    }.labelsHidden().pickerStyle(.segmented)
                }
                HStack {
                    Text(tr("Wired server","有线节点"))
                    TextField("IPv4",text:$draft.server).textFieldStyle(.roundedBorder)
                    if draft.transport == .iperf {
                        Text(tr("Port","端口"))
                        TextField("5201",text:$draft.iperfPort).textFieldStyle(.roundedBorder).frame(width:70)
                    } else {
                        Text("SSH")
                        TextField(tr("Alias or user@host","别名或 user@host"),text:$draft.sshAlias).textFieldStyle(.roundedBorder)
                    }
                }
                HStack {
                    Picker(tr("Streams","连接数"),selection:$draft.streams) { Text("1").tag(1); Text("4").tag(4) }.pickerStyle(.segmented).frame(width:175)
                    Spacer()
                    Picker(tr("Each way","每个方向"),selection:$draft.seconds) {
                        ForEach([5,8,12],id:\.self) { sec in Text("\(sec) s").tag(sec) }
                    }.pickerStyle(.segmented).frame(width:238)
                }
            }.panel()
            if draft.transport == .iperf {
                Text(tr("iPerf3 setup","iPerf3 准备")).font(.headline)
                Text(tr("On macOS, install iPerf3 using Homebrew. Start iPerf3 on a wired server in your private Wi-Fi subnet. Keep the server running for both directions.",
                        "在 Mac 上用 Homebrew 安装 iPerf3。在 Wi-Fi 同一私有子网内的有线节点上启动 iPerf3 服务，双向测试期间保持运行。"))
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
                VStack(alignment:.leading,spacing:6) {
                    Text("Mac      brew install iperf3")
                    let port = UInt16(draft.iperfPort) ?? 5201
                    Text(verbatim:"Server   iperf3 -s -p " + String(port))
                }.font(.system(.callout,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).panel(10)
                Text(SpeedEngine.iperfPath ?? tr("iPerf3 not detected on this Mac","这台 Mac 尚未检测到 iPerf3")).foregroundStyle(.secondary).font(.caption)
            } else {
                Text(tr("Existing SSH access","使用已有 SSH 登录")).font(.headline)
                Text(tr("Use a trusted SSH alias or user@host and the wired server’s private IPv4. The app pins that address and requires a known host key and noninteractive login. No passwords are stored.",
                        "填写可信 SSH 别名或 user@host 及有线节点私有 IPv4。程序固定连接该地址，需已有主机密钥和免交互登录，不保存密码。"))
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
                Text(tr("Requires Python 3 locally and /usr/bin/python3 and /usr/bin/timeout on Linux. The SSH session opens a temporary TCP port. If the direct preflight fails, SSH carries the test traffic. No permanent agent is installed.",
                        "Mac 需 Python 3，Linux 节点需 /usr/bin/python3 和 /usr/bin/timeout。通过 SSH 启动临时 TCP 端口。直连预检失败时尝试 SSH 传输。不会安装常驻服务。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    private var locations:some View {
        VStack(alignment:.leading,spacing:12) {
            Text(tr("Survey points","走测位置")).font(.headline)
            VStack(spacing:9) {
                ForEach(0..<5,id:\.self) { i in
                    HStack { Text("⌘\(i+1)").monospacedDigit().foregroundStyle(.secondary); TextField("",text:$draft.rooms[i]).textFieldStyle(.roundedBorder) }
                }
                Text(tr("⌘6 marks movement between points. AP names are managed separately in AP plan.",
                        "⌘6 标记正在移动。AP 名称在「配置核对」中单独管理。")).font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
            }.panel()
            HStack {
                Text(tr("Location permission allows macOS to return the SSID and BSSID. WalkFi does not request coordinates.",
                        "macOS 需要定位权限才能返回 Wi-Fi 名称和 BSSID。WalkFi 不请求地理坐标。"))
                    .font(.callout).fixedSize(horizontal:false,vertical:true)
                Button(tr("Location access","定位权限")) { model.allowAP() }
            }
            Text(tr("Recordings and CSV exports may include addresses, Wi-Fi names and notes. For support, share the anonymous report from Diagnose.",
                    "原始记录和 CSV 可能含网络名、地址与备注。对外分享时建议使用「AP 排障」中的匿名报告。"))
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
        }
    }
}
