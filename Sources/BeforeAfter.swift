import SwiftUI

extension SpeedRow {
    func references(in rows:[SpeedRow]) -> [SpeedRow] {
        rows.filter { comparable(to:$0) }.sorted { a,b in
            if (a.time < time) != (b.time < time) { return a.time < time }
            return abs(a.time.timeIntervalSince(time)) < abs(b.time.timeIntervalSince(time))
        }
    }
    /// Only pair runs that have the same endpoints and measurement method.
    /// V1 did not record its hardwired LAN IPs, so legacy runs pair only with other legacy runs.
    func comparable(to rhs:SpeedRow) -> Bool {
        guard valid, rhs.valid, id != rhs.id else { return false }
        return plan.mac == rhs.plan.mac && plan.effectiveBand == rhs.plan.effectiveBand &&
               plan.width == rhs.plan.width && plan.streams == rhs.plan.streams &&
               plan.seconds == rhs.plan.seconds && plan.idleCount == rhs.plan.idleCount &&
               server == rhs.server && router == rhs.router && speed.pathLabel == rhs.speed.pathLabel &&
               endpointPort == rhs.endpointPort
    }
}

struct BeforeAfter:View {
    let current:SpeedRow
    let choices:[SpeedRow]
    @State private var pinned:UUID?
    var body:some View {
        if let ref = choices.first(where:{$0.id == pinned}) ?? choices.first {
            VStack(alignment:.leading,spacing:10) {
                Divider()
                HStack {
                    Text(tr("Compare with","对照记录")).font(.headline)
                    Picker("",selection:Binding(get:{ref.id},set:{pinned = $0})) {
                        ForEach(choices) { row in
                            Text("CH \(row.plan.channel) · " + day.string(from:row.time)).tag(row.id)
                        }
                    }.labelsHidden().frame(width:192)
                    Spacer()
                    Text(tr("Selected − reference","所选记录 − 对照")).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing:14) {
                    delta(tr("Idle P95","空闲 P95"),current.gateway[0].p95,ref.gateway[0].p95,unit:"ms")
                    delta(tr("Download","下载"),current.speed.down?.mbps,ref.speed.down?.mbps,unit:"Mbps",moreIsGood:true)
                    delta(tr("Upload","上传"),current.speed.up?.mbps,ref.speed.up?.mbps,unit:"Mbps",moreIsGood:true)
                    delta("RSSI",current.signal,ref.signal,unit:"dB",neutral:true)
                }
                let change = abs((current.signal ?? 0) - (ref.signal ?? 0))
                let warn = current.signal == nil || ref.signal == nil || change > 5
                Text(warn ? tr("Signal differs by over 5 dB or is missing. Recheck position.", "信号差超过 5 dB 或缺失，请核对测点。") :
                        current.server.isEmpty ? tr("Legacy tests. Server addresses were not recorded.", "旧版测试未保存节点地址，请自行核对。") :
                        tr("Same BSSID, width, targets and method. Check position and background traffic.", "同一 BSSID、频宽、目标与方式。请核对位置和背景流量。"))
                    .font(.caption).foregroundStyle(warn ? Color.orange : .secondary)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    private func delta(_ label:String,_ a:Double?,_ b:Double?,unit:String,moreIsGood:Bool=false,neutral:Bool=false) -> some View {
        let difference: Double? = a.flatMap { x in b.map { x-$0 } }
        let value = difference ?? 0
        let favor = moreIsGood ? value > 0 : value < 0
        return VStack(alignment:.leading,spacing:3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text((value >= 0.05 ? "+" : "") + format(difference) + " " + unit).font(.system(size:14,weight:.semibold,design:.rounded)).monospacedDigit()
                .foregroundStyle(neutral || abs(value)<0.05 ? Color.primary : favor ? .aqua : .orange)
        }.lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth:.infinity,alignment:.leading)
    }
}
