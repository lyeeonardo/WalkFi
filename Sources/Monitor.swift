import AppKit
import Foundation
import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

final class Monitor: NSObject, ObservableObject, CLLocationManagerDelegate {
    let store: Archive
    init(store:Archive = Archive(), preferences:UserDefaults = .standard) {
        self.store = store
        self.defaults = preferences
        var config = Profile.read(from:preferences)
        #if !TESTING
        if preferences.object(forKey:"aliases") == nil,
           let previous = preferences.persistentDomain(forName:"local.walkfi.monitor"),
           let aliases = previous["aliases"] as? [String:String] {
            preferences.set(aliases,forKey:"aliases")
            config = Profile.read(from:preferences)
        }
        #endif
        self.profile = config
        self.room = config.rooms[0]
        self.names = preferences.dictionary(forKey:"aliases") as? [String:String] ?? [:]
        if let data = preferences.data(forKey:"planned.radios"),
           let plan = try? JSONDecoder().decode([String:ExpectedRadio].self, from:data) { self.expected = plan }
        super.init()
    }
    private lazy var source = WiFiSource()
    private lazy var location = CLLocationManager()
    private var started = false
    private var detector = Changes()
    private var timer: DispatchSourceTimer?
    private var activity: NSObjectProtocol?
    private var inFlight = 0
    private var activeURL: URL?
    private let defaults:UserDefaults
    var connectedEvents = true
    var speedEngine: SpeedEngine?
    var speedScript = Bundle.main.url(forResource:"lan_test",withExtension:"py")
    var speedIP = ""
    #if TESTING
    var offlineEcho: Double?
    var testLocalIP:String?
    #endif
    var speedPrevious = ("", "")
    var speedDone = false
    var speedSince = Date()
    var speedRequest = UUID()
    @Published var speedRows = [SpeedRow]()
    @Published var speedMac = ""
    @Published var speedFocus: UUID?
    @Published var speedTarget: Destination = .gateway
    var radio = Radio()
    var readTime = Date.distantPast
    var trace = Trace()
    var run: RunInfo?
    var lastRun: Saved?
    var sent = 0
    var finishing = false
    var recording: Bool { run != nil }
    var now = Date()
    var elapsed: String { run.map { duration(now.timeIntervalSince($0.start)) } ?? "00:00" }
    @Published var errors = ""
    @Published var page = 4
    @Published var room:String
    @Published var phase = loads[0]
    @Published var note = ""
    @Published var title = ""
    @Published var locationBlocked = false
    @Published var history: [Archived] = []
    @Published var selected: Saved?
    @Published var loading = false
    @Published var summaries: [Summary] = []
    @Published var comparing = false
    @Published var compareTarget: Destination = .gateway
    @Published var compareCount = 10
    @Published var names: [String:String] {
        didSet { defaults.set(names,forKey:"aliases") }
    }
    @Published var profile:Profile
    @Published var settingsOpen = false
    @Published var detectedRouter = ""
    @Published var diagnosticReport: DiagnosticReport?
    @Published var diagnosticBusy = false
    @Published var diagnosticSelection: UUID?
    var reportRequest = UUID()
    var apRequest = UUID()
    @Published var savedAPs = [String:KnownAP]()
    @Published var expected = [String:ExpectedRadio]() {
        didSet { defaults.set(try? JSONEncoder().encode(expected),forKey:"planned.radios") }
    }
    var returnToDiagnostics = false
    private var lastDiscovery = Date.distantPast
    var targets:Set<Destination> { profile.enabled }
    var fast:Bool { profile.fast }
    var slowPing:Bool { profile.slowPing }
    var rooms:[String] { profile.rooms }
    var ordered: [Destination] { Destination.allCases.filter { targets.contains($0) } }
    func saveSettings(_ new: Profile) {
        guard !recording else { return }
        let previous = rooms.firstIndex(of:room)
        profile = new
        if let index = previous { room = new.rooms[index] }
        defaults.set(try? JSONEncoder().encode(new),forKey:Profile.key)
        if started { source.setInterval(fast ? 0.5 : 1) }
    }
    var canStart:Bool { !recording && startIssue == nil }
    var startIssue:String? {
        if radio.iface.isEmpty || radio.state != .up || Date().timeIntervalSince(readTime)>3 { return tr("Waiting for Wi-Fi…", "等待连接 Wi-Fi…") }
        return profile.validate(router:detectedRouter,requireNetwork:true)
    }
    var apiStatus:String { startIssue ?? tr("Ready","准备就绪") }
    func showSettings() { settingsOpen = true }
    func launch() {
        guard !started else { return }
        started = true
        history = store.list()
        readSpeeds()
        loadAPs()
        if let first = history.first { diagnose(first) }
        store.failure = { [weak self] reason in
            self?.stop()
            self?.errors = tr("Recording stopped after a storage error. ","写入出错，走测已停止。") + "\(reason)"
        }
        source.receive = { [weak self] in self?.observe($0) }
        source.status = { [weak self] ok in self?.connectedEvents = ok }
        source.start(fast ? 0.5 : 1.0)
        location.delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(sleeping),name:NSWorkspace.willSleepNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(quitting),name:NSApplication.willTerminateNotification,object:nil)
    }
    @objc func sleeping() {
        if recording { mark(.gap,tr("Survey stopped for sleep","Mac 休眠，结束本次走测")); stop() }
    }
    @objc func quitting() {
        if recording {
            timer?.cancel(); timer = nil
            if isSpeed { endSpeed(tr("App quit","退出应用")) }
            if inFlight > 0 { mark(.gap,tr("Excluded unfinished probes on quit","退出时排除未完成的探测") + " · " + String(inFlight)) }
            complete()
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let v = manager.authorizationStatus
        DispatchQueue.main.async { self.locationBlocked = v == .restricted || v == .denied }
    }
    func allowAP() {
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        } else if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }
    func observe(_ s: Reading) {
        objectWillChange.send()
        if started && (s.radio.iface != radio.iface || s.radio.state != radio.state ||
                       s.radio.bssid != radio.bssid || s.time.timeIntervalSince(lastDiscovery) > 5) {
            lastDiscovery = s.time
            let iface = s.radio.iface
            let router = s.radio.state == .up ? InterfaceIPv4.router(for:iface) : ""
            if detectedRouter != router { detectedRouter = router }
        }
        radio = s.radio
        readTime = s.time
        now = s.time
        trace.readings.append(s)
        if recording { store.append(.reading(s)) }
        for e in detector.update(s) { add(e) }
        if let b = run?.bench, !finishing {
            if let reason = b.mismatch(radio) { failSpeed(reason) }
            else if localTestAddress != speedIP { failSpeed(tr("Wi-Fi address changed","Wi-Fi 地址变化")) }
            else if trace.marks.last?.kind == .gap { failSpeed(tr("Wi-Fi sampling interrupted","无线采样中断")) }
        }
        if trace.readings.count > 2500 { trace.readings.removeFirst(250) }
    }
    func mark(_ kind: Mark.Kind,_ message: String) {
        objectWillChange.send()
        add(Mark(time:Date(),kind:kind,text:message))
    }
    private func add(_ m: Mark) {
        trace.marks.append(m)
        if recording { store.append(.mark(m)) }
        if trace.marks.count > 600 { trace.marks.removeFirst(50) }
    }
    func locate(_ value: String) {
        guard !isSpeed, room != value else { return }
        room = value
        mark(.room,value)
    }
    func setLoad(_ value: String) {
        guard !isSpeed, phase != value else { return }
        phase = value; mark(.phase,value)
    }
    func makeNote() {
        let n = note.trimmingCharacters(in:.whitespacesAndNewlines)
        mark(.note,n.isEmpty ? tr("Marker","手动标记") : String(n.prefix(160)))
        note = ""
    }
    func start(fixed: Bool, bench: BenchPlan? = nil) {
        guard !recording, bench != nil || canStart else { return }
        let label = title.trimmingCharacters(in:.whitespacesAndNewlines)
        let t = Date()
        var info = RunInfo(start:t,title:label.isEmpty ? namedLocation(room) + (fixed ? tr(" · Baseline"," · 定点") : tr(" · Survey"," · 走测")) : String(label.prefix(80)),targets:ordered,interval:fixed || !slowPing ? 0.34 : 1.0,fixed:fixed,initialRoom:room,wanIP:targets.contains(.wan) ? profile.remote : "",wifiSeconds:fast ? 0.5 : 1)
        if let b = bench {
            info.title = b.alias + " · CH " + String(b.channel) + tr(" · Speed test"," · 测速")
            info.initialRoom = b.alias; info.targets = [.gateway,.home]
            info.bench = b; info.interval = 0.34; info.wifiSeconds = 0.5
        }
        info.endpoints = Dictionary(uniqueKeysWithValues:info.targets.map{ ($0.rawValue,profile.address($0,router:detectedRouter)) })
        info.tcpPort = info.targets.contains(.media) ? profile.port(.media) : nil
        if bench != nil { info.wanIP = "" }
        do { activeURL = try store.begin(info) }
        catch { errors = tr("Could not create a recording. ","无法新建记录。") + "\(error.localizedDescription)"; return }
        objectWillChange.send()
        now = t; run = info; sent = 0; finishing = false; inFlight = 0
        lastRun = nil
        trace = Trace()
        if let b = bench {
            speedPrevious = (room,phase)
            room = b.alias; phase = "连接中"; speedDone = false
            speedSince = t; speedFocus = nil
            trace.speed = SpeedResult()
            if started { source.setInterval(0.5) }
        }
        detector = Changes()
        let initial = Reading(time:readTime,radio:radio)
        trace.readings.append(initial); store.append(.reading(initial))
        _ = detector.update(initial)
        mark(.room,room); mark(.phase,phase)
        activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep],reason:tr("Wi-Fi survey","Wi-Fi 走测定时采样"))
        let ticker = DispatchSource.makeTimerSource(queue:.main)
        ticker.schedule(deadline:.now(),repeating:info.interval,leeway:.milliseconds(4))
        ticker.setEventHandler { [weak self] in self?.sendRound() }
        timer = ticker; ticker.resume()
        if let b = bench { launchSpeed(b,info.id) }
    }
    private func sendRound() {
        guard let info = run, !finishing else { return }
        let t = Date()
        if let b = info.bench {
            if t.timeIntervalSince(readTime) > 3 { failSpeed(tr("No fresh Wi-Fi samples","Wi-Fi 采样超时")); return }
            if t.timeIntervalSince(info.start) > 80 { failSpeed(tr("Test timed out. Check server and LAN.","测速超时，请检查 SSH 和局域网")); return }
            if phase == "连接中" { return }
            if phase == loads[0] && sent == b.idleCount { return }
        }
        sent += 1
        let stale = t.timeIntervalSince(readTime) > 3
        let sample = Reading(time:readTime,radio:stale ? Radio(iface:radio.iface) : radio)
        let number = sent
        let context = Round(seq:number,time:t,sample:sample,room:room,phase:phase,pings:[])
        let net = radio.iface
        let batch = Pending(round:context)
        inFlight += 1
        for d in info.targets {
            DispatchQueue.global(qos:.userInitiated).async {
                let delta = Date().timeIntervalSince(t)
                #if TESTING
                let value = self.offlineEcho.map { ResultPoint(ms:$0) } ?? Echo.measure(info.ip(d),port:info.port(d),interface:net)
                #else
                let value = Echo.measure(info.ip(d),port:info.port(d),interface:net)
                #endif
                DispatchQueue.main.async {
                    guard self.run?.id == info.id else { return }
                    batch.round.pings.append(Ping(target:d,result:value,offset:delta))
                    if batch.round.pings.count == info.targets.count {
                        self.got(batch.round)
                    }
                }
            }
        }
        if let b = info.bench, sent == b.idleCount {
            speedLater(1.1,info.id) { $0.requestSpeed("down") }
        }
        if info.fixed && sent >= pingRounds { stop() }
    }
    private final class Pending {
        var round: Round
        init(round:Round) { self.round = round }
    }
    private func got(_ r: Round) {
        objectWillChange.send()
        inFlight -= 1
        trace.insert(r)
        if trace.rounds.count > 4000 { trace.rounds.removeFirst(500) }
        store.append(.round(r))
        if finishing && inFlight == 0 { complete() }
    }
    func stop() {
        guard recording && !finishing else { return }
        objectWillChange.send()
        timer?.cancel(); timer = nil; finishing = true
        if isSpeed { endSpeed(tr("Stopped manually","手动停止")) }
        if inFlight == 0 { complete() }
    }
    private func complete() {
        if let token = activity { ProcessInfo.processInfo.endActivity(token); activity = nil }
        guard let info = run else { return }
        let url = activeURL
        if let result = trace.speed { store.append(.speed(result)) }
        do { try store.finish() }
        catch { errors = tr("Save failed. Check free storage. ","记录未能完整保存，请检查磁盘空间。") + "\(error.localizedDescription)" }
        run = nil; finishing = false; activeURL = nil
        lastRun = Saved(info:info,trace:trace,end:Date())
        history = store.list()
        if info.bench != nil {
            (room,phase) = speedPrevious
            if started { source.setInterval(fast ? 0.5 : 1) }
            speedFocus = info.id
            readSpeeds()
        }
        if let u = url {
            open(u)
            diagnose(Archived(info:info,url:u))
        }
        loadAPs()
        if info.bench == nil { title = "" }
        if returnToDiagnostics && page == 0 { page = 4 }
        returnToDiagnostics = false
        if page == 2 { compare() }
    }
    private var request = UUID()
    func open(_ url: URL) {
        let id = UUID()
        request = id; loading = true
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try Archive.load(url) }
            DispatchQueue.main.async {
                guard self.request == id else { return }
                self.loading = false
                do { self.selected = try result.get() }
                catch { self.errors = tr("Load failed. ","加载失败。") + "\(error.localizedDescription)" }
            }
        }
    }
    private var query = UUID()
    func compare() {
        let key = UUID()
        query = key; comparing = true
        let records = Array(history.prefix(compareCount))
        let target = compareTarget
        DispatchQueue.global(qos:.userInitiated).async {
            var rows: [Summary] = []
            var failed = 0
            for file in records {
                do {
                    let s = try Archive.load(file.url,roundsOnly:true)
                    rows.append(contentsOf:Summary.make(s,target:target))
                } catch { failed += 1 }
            }
            let loaded = rows, skipped = failed
            DispatchQueue.main.async {
                guard key == self.query else { return }
                self.summaries = loaded; self.comparing = false
                if skipped > 0 { self.errors = tr("Unreadable sessions","无法读取的记录") + " · " + String(skipped) }
            }
        }
    }
    func export(_ s: Saved) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "WalkFi-" + stamp("yyyyMMdd-HHmmss").string(from:s.info.start) + ".csv"
        let aliases = names
        panel.begin { choice in
            guard choice == .OK, let url = panel.url else { return }
            DispatchQueue.global(qos:.userInitiated).async {
                do { try Archive.csv(s,names:aliases).write(to:url,options:.atomic) }
                catch { DispatchQueue.main.async { self.errors = error.localizedDescription } }
            }
        }
    }
}
