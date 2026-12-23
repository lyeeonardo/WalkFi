import SwiftUI
import AppKit

struct MainPanel: View {
    @ObservedObject var model: Monitor
    var body: some View {
        VStack(spacing:13) {
            HStack(spacing:10) {
                Image(systemName:"wifi").font(.system(size:16,weight:.bold)).foregroundStyle(.white).frame(width:31,height:31).background(LinearGradient(colors:[Color.royal,.aqua],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:9))
                Text("WalkFi").font(.system(size:19,weight:.bold,design:.rounded))
                Spacer()
                Picker("",selection:$model.page) {
                    Text(tr("Live","实时")).tag(0)
                    Text(tr("Diagnose","AP 排障")).tag(4)
                    Text(tr("AP plan","配置核对")).tag(5)
                    Text(tr("Speed test","信道测速")).tag(3)
                    Text(tr("Replay","回看")).tag(1)
                    Text(tr("Compare","对比")).tag(2)
                }.pickerStyle(.segmented).labelsHidden().frame(width:530)
                Spacer()
                if model.recording {
                    Legend(name:tr("Recording  ","记录中  ") + model.elapsed,color:.red)
                } else if model.lastRun != nil {
                    Button(tr("Saved · Diagnose","已保存 · 看诊断")) { model.page = 4 }.buttonStyle(.link).font(.callout)
                } else {
                    Legend(name:tr("Wi-Fi only","仅监测 Wi-Fi"),color:.aqua)
                }
                Button { model.showSettings() } label: { Image(systemName:"gearshape").font(.system(size:15)) }.buttonStyle(.plain).help(tr("Settings","探测设置")).keyboardShortcut(",",modifiers:.command)
            }.padding(.horizontal,3)
            switch model.page {
            case 5: APPlanView(model:model)
            case 4: ReportView(model:model)
            case 3: SpeedPanel(model:model)
            case 1: Replay(model:model)
            case 2: Comparison(model:model)
            default: Dashboard(model:model,settings:$model.settingsOpen)
            }
        }.padding(16).frame(minWidth:1060,minHeight:695).background(Color.ground).tint(.royal)
        .sheet(isPresented:$model.settingsOpen) { Preferences(model:model) }
        .alert("WalkFi",isPresented:Binding(get:{!model.errors.isEmpty},set:{ if !$0 { model.errors = "" } })) {
            Button(tr("OK","好")) { model.errors = "" }
        } message:{ Text(model.errors) }
    }
}
struct MenuItems: View {
    @ObservedObject var model: Monitor
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Button(tr("Show WalkFi","显示 WalkFi")) {
            openWindow(id:"monitor")
            NSApp.activate(ignoringOtherApps:true)
        }
        Text(model.radio.name + " · " + model.radio.ap(model.names))
        Text(model.radio.spectrum)
        if model.recording {
            Text(model.room + "  " + model.elapsed)
            Button(tr("Stop and save","结束并保存")) { model.stop() }.disabled(model.finishing)
        }
        Divider()
        Button(tr("Quit WalkFi","退出 WalkFi")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
#if !TESTING
@main struct WalkFiApp: App {
    @StateObject private var model = Monitor()
    var body: some Scene {
        Window("WalkFi",id:"monitor") {
            MainPanel(model:model).onAppear { model.launch() }
        }.defaultSize(width:1170,height:765).windowResizability(.contentMinSize)
        MenuBarExtra {
            MenuItems(model:model)
        } label: {
            let r = model.radio
            Text((model.recording ? "● " : "") + (r.rssi.map{String($0)} ?? "Wi-Fi") + " · CH " + r.ch)
        }
    }
}
#endif

struct PrimaryButton:ButtonStyle {
    @Environment(\.isEnabled) var enabled
    var stop = false
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:12,weight:.semibold))
            .lineLimit(1).foregroundStyle(Color.white).padding(.horizontal,12).frame(minHeight:32)
            .background(stop ? Color(red:0.82,green:0.16,blue:0.19) : Color(red:0.11,green:0.37,blue:0.85),in:RoundedRectangle(cornerRadius:8))
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.72 : 1)
    }
}
