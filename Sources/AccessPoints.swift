import Foundation
import SwiftUI

struct ExpectedRadio: Codable,Equatable {
    let band: String
    let channel: Int
    let width: Int
    func matches(_ r:Radio) -> Bool { r.channel == channel && r.width == width && r.band == band }
}

struct KnownAP:Identifiable {
    let id:String
    let radio:Radio
    let time:Date
    var block:[Int] {
        ChannelBlock.members(primary:radio.channel ?? 0,width:radio.width ?? 0,band:radio.band ?? "")
    }
    init?(_ reading:Reading) {
        let r = reading.radio
        guard r.state == .up, let id = r.bssid, r.channel != nil, r.width != nil, r.band != nil else { return nil }
        self.id = id; self.radio = r; self.time = reading.time
    }
    func overlaps(_ other:KnownAP) -> Bool {
        guard other.id != id, radio.band == other.radio.band, radio.ssid != nil, radio.ssid == other.radio.ssid else { return false }
        return !Set(block).isDisjoint(with:other.block)
    }
}

extension Monitor {
    var knownAPs:[KnownAP] {
        var list = savedAPs
        if let current = KnownAP(Reading(time:readTime, radio:radio)) { list[current.id] = current }
        return list.values.sorted { a,b in
            if a.id == radio.bssid { return true }
            if b.id == radio.bssid { return false }
            return (names[a.id] ?? a.id) < (names[b.id] ?? b.id)
        }
    }
    func loadAPs() {
        let key = UUID()
        apRequest = key
        let list = Array(history.prefix(50))
        DispatchQueue.global(qos:.utility).async {
            var map = [String:KnownAP]()
            for file in list {
                autoreleasepool {
                    guard let s = try? Archive.load(file.url) else { return }
                    for r in s.trace.readings.reversed() {
                        guard let ap = KnownAP(r), map[ap.id] == nil else { continue }
                        map[ap.id] = ap
                    }
                }
            }
            let ready = map
            DispatchQueue.main.async {
                if key == self.apRequest { self.savedAPs = ready }
            }
        }
    }
}

struct APPlanView: View {
    @ObservedObject var model: Monitor
    @State private var edit:KnownAP?
    @State private var showAll = false
    var body: some View {
        let list = model.knownAPs.filter { showAll || model.radio.ssid == nil || model.radio.ssid == $0.radio.ssid }
        let overlap = list.filter { ap in list.contains(where:ap.overlaps) }.count
        let drift = list.filter { model.expected[$0.id]?.matches($0.radio) == false }.count
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:15) {
                VStack(alignment:.leading,spacing:5) {
                    Text(tr("AP settings","AP 配置核对")).font(.title2.bold())
                    Text(tr("Last observation per BSSID from the latest 50 recordings and your current connection.",
                            "汇总最近 50 条记录和当前连接，每个 BSSID 展示最后一次观测。"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(tr("All networks","全部网络"),isOn:$showAll).disabled(model.radio.ssid == nil)
                Button { model.loadAPs() } label:{ Image(systemName:"arrow.clockwise") }.help(tr("Refresh from recordings","从记录刷新"))
            }.panel()
            HStack(spacing:24) {
                Metric(title:tr("Observed radios","已识别 BSSID"),value:String(list.count),unit:"",sub:tr("One radio can advertise multiple BSSIDs","同一射频可有多个 BSSID"),accent:.royal)
                Divider()
                Metric(title:tr("Shared 20 MHz blocks","有频谱重叠的 BSSID"),value:String(overlap),unit:"",sub:tr("Same SSID · verify concurrently","相同网络名 · 建议并发验证"),accent:overlap > 0 ? .orange : .aqua)
                Divider()
                Metric(title:tr("Different from plan","实测与计划不符"),value:String(drift),unit:"",sub:tr("Compare channel, band and width","核对主信道、频段和频宽"),accent:drift > 0 ? .orange : .aqua)
            }.frame(height:66).panel()
            if list.isEmpty {
                VStack(spacing:14) {
                    Image(systemName:"wifi.router").font(.system(size:32)).foregroundStyle(Color.royal)
                    Text(tr("Identify your first AP","识别第一个接入点")).font(.title3.bold())
                    Text(tr("Allow location access for BSSID, then visit each AP during a survey.",
                            "授权定位以读取 BSSID，然后开始走测，依次连接各 AP。")).foregroundStyle(.secondary)
                    HStack {
                        Button(tr("Location access","定位权限")) { model.allowAP() }
                        Button(tr("Open live view","进入实时页")) { model.page = 0 }.buttonStyle(PrimaryButton())
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).panel()
            } else {
                VStack(alignment:.leading,spacing:10) {
                    HStack(spacing:12) {
                        Text(tr("AP / last seen","AP / 观测时间")).frame(width:160,alignment:.leading)
                        Text(tr("Observed","实际连接")).frame(width:133,alignment:.leading)
                        Text(tr("20 MHz subchannels · primary highlighted","20 MHz 子信道 · 深色为主信道")).frame(maxWidth:.infinity,alignment:.leading)
                        Text(tr("Expected","计划配置")).frame(width:147,alignment:.leading)
                        Text("").frame(width:72)
                    }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,10)
                    Divider()
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(list) { ap in
                                entry(ap,list.filter(ap.overlaps))
                                Divider()
                            }
                        }
                    }
                    Label(tr("Shared spectrum alone cannot prove interference. Test nearby APs under load. Historical settings may have changed.",
                             "频谱重叠无法单独证明干扰，请在相邻 AP 并发时验证。历史观测可能与当前配置不同。"),systemImage:"info.circle")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.panel()
            }
        }.sheet(item:$edit) { ap in APSettings(model:model,ap:ap) }
    }
    private func entry(_ ap:KnownAP,_ nearby:[KnownAP]) -> some View {
        let r = ap.radio, current = r.bssid == model.radio.bssid
        let expected = model.expected[ap.id]
        let shared = nearby.map { $0.radio.ap(model.names) }.joined(separator:", ")
        return HStack(spacing:12) {
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:5) {
                    if current { Circle().fill(Color.aqua).frame(width:7,height:7) }
                    Text(r.ap(model.names)).fontWeight(.semibold)
                }
                Text(current ? tr("Connected","当前连接") : day.string(from:ap.time)).font(.caption).foregroundStyle(current ? Color.aqua : .secondary)
            }.frame(width:160,alignment:.leading).help(ap.id + " · " + r.name)
            VStack(alignment:.leading,spacing:4) {
                Text("CH " + r.ch).font(.system(size:15,weight:.semibold,design:.rounded))
                Text(r.spectrum).font(.caption).foregroundStyle(.secondary)
            }.frame(width:133,alignment:.leading)
            VStack(alignment:.leading,spacing:5) {
                if ap.block.isEmpty {
                    Text(tr("Block unavailable","无法推算频谱组")).font(.callout).foregroundStyle(.secondary)
                } else {
                    HStack(spacing:3) {
                        ForEach(ap.block,id:\.self) { ch in
                            Text(String(ch)).font(.system(size:11,weight:.semibold,design:.rounded))
                                .frame(minWidth:20,maxWidth:52,minHeight:23)
                                .foregroundStyle(ch == r.channel ? Color.white : Color.royal)
                                .background(ch == r.channel ? Color.royal : Color.royal.opacity(0.10),in:RoundedRectangle(cornerRadius:5))
                        }
                    }
                }
                Text(nearby.isEmpty ? "—" : tr("Shares with ","重叠 · ") + shared)
                    .font(.caption).foregroundStyle(.secondary).help(shared)
            }.frame(maxWidth:.infinity,alignment:.leading)
            VStack(alignment:.leading,spacing:4) {
                if let p = expected {
                    Text("CH \(p.channel) · \(p.width) MHz")
                    Text(p.matches(r) ? tr("Matches","符合计划") : tr("Check settings","请核对配置"))
                        .font(.caption).foregroundStyle(p.matches(r) ? Color.aqua : .orange)
                } else { Text(tr("No plan","未设置")).foregroundStyle(.secondary) }
            }.frame(width:147,alignment:.leading)
            Button(tr("Edit","编辑")) { edit = ap }.frame(width:72,alignment:.trailing)
        }.lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal,10).frame(height:65)
    }
}

struct APSettings:View {
    @ObservedObject var model: Monitor
    let ap:KnownAP
    @Environment(\.dismiss) var dismiss
    @State private var alias = ""
    @State private var enabled = false
    @State private var primary = ""
    @State private var width = 80
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(tr("AP settings","AP 设置")).font(.title2.bold())
            Text(ap.id + " · " + ap.radio.spectrum).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
            TextField(tr("AP name","AP 名称"),text:$alias).textFieldStyle(.roundedBorder)
            Toggle(tr("Check this radio against a plan","核对该射频的计划配置"),isOn:$enabled)
            HStack {
                Text("CH")
                TextField("",text:$primary).textFieldStyle(.roundedBorder).frame(width:64)
                Picker(tr("Width","频宽"),selection:$width) {
                    ForEach([20,40,80,160,320],id:\.self) { w in Text("\(w) MHz").tag(w) }
                }
            }.disabled(!enabled)
            Text(tr("Saved locally. Change channels in your AP controller. Use frequencies and widths supported in your region.",
                    "计划仅保存到本机。请在 AP 控制器中修改配置，并遵循本地区的频段和频宽要求。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button(tr("Cancel","取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save","保存")) {
                    let name = String(alias.trimmingCharacters(in:.whitespacesAndNewlines).prefix(30))
                    model.names[ap.id] = name.isEmpty ? nil : name
                    if enabled, let ch = Int(primary) {
                        model.expected[ap.id] = ExpectedRadio(band:ap.radio.band ?? "",channel:ch,width:width)
                    } else { model.expected.removeValue(forKey:ap.id) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(enabled && !(1...233).contains(Int(primary) ?? 0))
            }
        }.padding(24).frame(width:410).onAppear {
            let expected = model.expected[ap.id]
            alias = model.names[ap.id] ?? ""
            enabled = expected != nil
            primary = String(expected?.channel ?? ap.radio.channel ?? 0)
            width = expected?.width ?? ap.radio.width ?? 80
        }
    }
}
