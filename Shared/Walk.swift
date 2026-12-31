import CoreLocation
import Foundation
import simd
import SurveyKit

/// How the recorder reaches the phone's position: a cable on the Mac, a direct call on the phone.
protocol PhoneLink: AnyObject {
    var onMessage: ((PhoneMessage, Double) -> Void)? { get set }
    var onChange: ((Bool) -> Void)? { get set }
    func start()
    func send(_ m: MacMessage)
}
/// What this device can learn about Wi-Fi.
protocol Ears: AnyObject {
    var network: String? { get }
    var accessPoint: String? { get }
    /// Seconds a scan takes, and seconds until the next can be real.
    var scanLasts: Double { get }
    var cooldown: Double { get }
    /// iOS never lets an app list the networks around it.
    var hearsNeighbors: Bool { get }
    /// Whether this device is on Wi-Fi now.
    var onWiFi: Bool { get }
    func read(_ p: (times: [Double], lost: Int)) -> LiveSample?
    func scan() async -> [Network]?
}

/// Records Wi-Fi while the phone reports where it is. The Mac app and the phone on its own both run this.
@MainActor
final class Walk: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var connected = false
    /// The phone started recording by itself before it was plugged in, and finishes that first.
    @Published var phoneAlone = false
    /// The house scan that is open: shown on the map, and what new walks are added to.
    @Published private(set) var house: House?
    /// Every saved house scan, newest first.
    @Published private(set) var houses: [House] = []
    @Published var state = WalkState()
    @Published var signal: LiveSample?
    @Published var namesAllowed = false
    @Published var tracking = false
    @Published var walkName = "Walk"
    @Published var ownNames: String { didSet { if !testing { UserDefaults.standard.set(ownNames, forKey: "ownNames") } } }
    @Published var speed: SpeedSource { didSet { if !testing { UserDefaults.standard.set(speed.rawValue, forKey: "speed") } } }
    /// The band the user means to walk. The device picks its own, so this only warns.
    @Published var target: String? { didSet { onTarget?(target) } }
    var onTarget: ((String?) -> Void)?
    @Published var server: String { didSet { UserDefaults.standard.set(server, forKey: "server") } }
    /// Set to a walk's id when the viewer should reload.
    var onSaved: ((UUID?) -> Void)?

    let library = Library()
    private let link: PhoneLink, radio: Ears, place = CLLocationManager()
    private var solo: Bool { !radio.hearsNeighbors }
    /// The last reading that had a signal. On the phone most readings have none.
    private var heard: LiveSample?, linkWas: LiveSample?
    private var pinger: Pinger?
    private var joiner = Joiner()
    private var survey: Survey?
    /// Names the recording in progress. `combined` when the phone started it as part of a house scan.
    private var session: UUID?, combined = false
    /// A house from the phone that did not fit on the disk, tried again with every save.
    private var unsaved: House?
    /// Readings that were thrown away are still on the disk, because writing failed.
    private var leftover = false
    /// The house on the phone that is connected now.
    private var phoneHouse: House?
    /// The house as scanned so far, shown live but not saved.
    private var draft: House?
    /// The walk as it was before rooms were added, to go back to if that is cancelled.
    private var earlier: Survey?
    private var oldPath: [[Float]] = []
    /// Changes when a room is thrown away, so a scan that was running for it is ignored.
    private var take = 0
    private var holdEnds = 0.0, stepBegan = 0.0, troubleEnds = 0.0
    /// Phone position for the dot on the map; nil when unknown.
    var onPosition: (([Float]?) -> Void)?
    private var pings: [Int: Double] = [:], pingID = 0
    private var lastScan = -99.0, ticks = 0, lastOnline = 0.0
    /// Set when tools/fake-phone.py stands in for the iPhone.
    private let testing = ProcessInfo.processInfo.environment["WIFIMAP_LOCAL"] != nil
    private var uptime: Double { ProcessInfo.processInfo.systemUptime }

    init(link: PhoneLink, radio: Ears) {
        self.link = link; self.radio = radio
        let d = UserDefaults.standard
        ownNames = d.string(forKey: "ownNames") ?? ""
        speed = SpeedSource(rawValue: d.string(forKey: "speed") ?? "") ?? .internet
        server = d.string(forKey: "server") ?? ""
        super.init()
        house = library.house(); houses = library.houses()
        if testing { ownNames = ProcessInfo.processInfo.environment["WIFIMAP_NAMES"] ?? "Home"; speed = .off }
        #if os(macOS)
        place.delegate = self
        if !testing { place.requestWhenInUseAuthorization() }
        ping(Pinger.router())
        #endif
        link.onChange = { [weak self] up in Task { @MainActor in self?.linkChanged(up) } }
        link.onMessage = { [weak self] m, at in Task { @MainActor in self?.receive(m, at) } }
        link.start()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        // The signal reading changes several times a second, so reading it this often
        // gives one about every 20 cm at a slow walk.
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.sample() } }
    }

    /// Starts measuring lag to this router. Nil stops it.
    func ping(_ router: String?) { pinger = router.flatMap(Pinger.init); pinger?.pause(state.paused || state.holdStill != nil) }

    /// What a USB adapter heard. It keeps listening during a scan: standing still only helps it.
    func hear(_ h: [Heard]) { if survey != nil, !state.paused { joiner.add(h.filter { $0.t >= hearFrom }) } }
    /// Readings arrive a few seconds late, so some from before the start or during a pause still come in after it.
    private var hearFrom = 0.0

    private func sample() {
        guard survey != nil, !state.paused, state.holdStill == nil, let s = radio.read(pinger?.take() ?? ([], 0)) else { return }
        show(s); joiner.add(s)
        guard s.rssi != nil else { return }
        defer { linkWas = s }
        guard let w = linkWas, s.t - w.t < 10 else { return }
        if let a = w.bssid, let b = s.bssid, Self.box(a) != Self.box(b) { state.note = "Moved to another access point here." }
        else if w.band != s.band { state.note = "Switched from \(w.band) to \(s.band) GHz here." }
        else if w.bssid == nil || s.bssid == nil, w.ch != s.ch { state.note = "Moved to channel \(s.ch) here, probably another access point." }
        else { return }
        state.switches += 1; push()
    }

    /// The part of an address that every radio in one access point shares. Matches Viewer/roam.js.
    private static func box(_ b: String) -> String { b.lowercased().split(separator: ":").dropFirst(2).prefix(3).joined(separator: ":") }

    private func show(_ s: LiveSample?) {
        if s?.rssi != nil { heard = s }
        guard var s, solo else { signal = s; return }
        // The phone hears its signal only now and then, so keep showing the last one for a moment.
        if s.rssi == nil, let h = heard, s.t - h.t < 4 { s.rssi = h.rssi; s.band = h.band; s.ch = h.ch }
        if s.rtt == nil { s.rtt = signal?.rtt }
        signal = s
    }

    #if os(macOS)
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            namesAllowed = place.authorizationStatus == .authorizedAlways || place.authorizationStatus == .authorized
            fillName()
        }
    }
    #endif
    private func fillName() { if ownNames.isEmpty, let n = radio.network { ownNames = n } }

    // MARK: link

    private func linkChanged(_ up: Bool) {
        connected = up; phoneAlone = false; phoneHouse = nil; tracking = false; pings = [:]
        if !up { onPosition?(nil) }
        // A restarted phone has a different clock.
        if up { joiner.clock.reset(); link.send(.resume(after: joiner.track.lastSeq)); push(); sendSpots() }
    }

    /// Gives the phone the finished walks of the house it already has. Never another house:
    /// this may be someone else's phone.
    private func share(_ house: House) {
        guard !solo else { return }
        for s in library.walks(of: house) where s.id != survey?.id && s.phone != true { link.send(.walk(s)) }
        if let n = library.names(house.id) { link.send(.names(house: house.id, n)) }
    }
    /// The walk being recorded, which must not be renamed or deleted under the recorder.
    var recording: UUID? { survey?.id }
    func rename(_ id: UUID, to name: String) {
        guard id != recording, var s = library.walk(id) else { return }
        s.name = name
        do { try library.save(s); onSaved?(nil) } catch { state.note = "Could not rename the walk: \(error.localizedDescription)" }
    }
    func delete(_ id: UUID) {
        guard id != recording else { return }
        do { try library.delete(id); onSaved?(nil) } catch { state.note = "Could not delete the walk: \(error.localizedDescription)" }
    }

    private func receive(_ m: PhoneMessage, _ at: Double) {
        switch m {
        case .hello: break
        case let .alone(a): phoneAlone = a
        case let .pong(id, phone): if let s = pings.removeValue(forKey: id) { joiner.clock.add(sent: s, received: at, phone: phone) }
        case let .house(h):
            phoneHouse = h; defer { share(h) }
            // Another house is still being recorded here, and stays on the map until that ends.
            if let s = survey, s.house != h.id {
                do { try library.save(h); houses = library.houses() } catch { state.note = "Could not save \(h.title): \(error.localizedDescription)" }
                return
            }
            draft = nil
            guard h != house else { return }
            do { try keep(h); unsaved = nil; if survey == nil { saved() }; onSaved?(nil) } catch { unsaved = h; state.unsaved = true; state.note = "Could not save the house: \(error.localizedDescription)" }
        case let .saved(h):
            guard !library.isDeleted(h.id) else { return }
            if library.house(h.id) != h { do { try library.save(h); houses = library.houses(); if h.id == house?.id { house = h }; onSaved?(nil) } catch { state.note = "Could not save \(h.title): \(error.localizedDescription)" } }
            share(h)
        case let .poses(p): joiner.track.add(p); if let l = p.last { tracking = l.ok; onPosition?(l.ok ? l.p : nil) }
        case let .draft(h): draft = h; onSaved?(nil)
        case let .discard(t, id, lost): if session == id { discard(since: t, lost: lost == true) }
        case let .accessPoint(a):
            var a = a; a.t = uptime
            survey?.aps.append(a)
            state.note = survey == nil ? "Start a walk before marking an access point." : "Marked \(a.name)."
            push(); save()
        case let .command(c): run(c)
        case let .finish(id, cancel):
            guard survey != nil, session == id else { push(); return }
            run(cancel ? .cancelWalk : .endWalk)
        case let .walk(s):
            do { if try library.merge(s), s.house == house?.id { onSaved?(nil) } } catch { state.note = "Could not save the phone's walk: \(error.localizedDescription)" }
        case let .startTogether(house, id): start(newHouse: house, as: id); state.answering = id; push()
            // Said once: asking again for the same house must not be met by this old answer.
            state.answering = nil
        }
    }

    func run(_ c: Command) {
        switch c {
        case .startWalk: start()
        case .endWalk: end()
        case .scanHere: Task { await scanHere() }
        case .cancelWalk:
            guard let s = survey else { return }
            guard undo(s) else { return }
            survey = nil; leftover = false; draft = nil; take += 1; pinger?.pause(false)
            state = WalkState(); state.note = "Scan cancelled."; push(); onSaved?(nil)
        case .pause, .resume:
            guard survey != nil else { return }
            state.paused = c == .pause; hearFrom = uptime; pinger?.pause(state.paused); push()
        }
    }

    private func keep(_ h: House) throws { try library.save(h); try library.open(h.id); house = h; houses = library.houses() }
    func refresh() { houses = library.houses(); onSaved?(nil) }
    /// Shows another house scan. Not while recording, because the walk belongs to the open one.
    func open(_ h: House) {
        guard survey == nil, h.id != house?.id, let h = library.house(h.id) else { return }
        do { try library.open(h.id); house = h; onSaved?(nil) } catch { state.note = "Could not open that scan: \(error.localizedDescription)" }
    }
    /// Removes a house scan and its walks from this device.
    func delete(_ h: House) {
        guard survey == nil else { return }
        do { try library.delete(house: h.id) } catch { state.note = "Could not delete the scan: \(error.localizedDescription)" }
        houses = library.houses(); house = library.house(); onSaved?(nil)
    }

    // MARK: walk

    /// Puts the walk on disk back as it was before this recording. If that fails, the recording is kept.
    private func undo(_ s: Survey) -> Bool {
        do { if let earlier { try library.save(earlier) } else { try library.discard(s) }; return true } catch { state.note = "Could not cancel: \(error.localizedDescription) Free up space, then try again."; push(); return false }
    }

    var names: [String] { ownNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// `newHouse` is set when the house is being scanned during this same walk.
    private func start(newHouse: UUID? = nil, as id: UUID = UUID()) {
        // The phone restarted partway through this house, so carry on with the same walk.
        let resumes = combined && newHouse != nil && survey?.house == newHouse
        // Left over from a scan of another house that the phone never finished.
        let abandoned = combined && newHouse != nil && survey.map { library.house($0.house) == nil } ?? false
        guard survey == nil || resumes || abandoned else { state.note = solo ? "A walk is already running." : "A walk is already running. End it on the Mac first."; push(); return }
        fillName()
        let problem: String? = house == nil && phoneHouse == nil && newHouse == nil ? "Scan the house on the iPhone first."
            : solo ? nil
            : !connected ? "Connect the iPhone by cable."
            : phoneAlone ? "The iPhone is recording by itself. End that walk on the phone first."
            : !namesAllowed && !testing ? "Allow location access so macOS shows network names."
            : names.isEmpty ? "Enter your Wi-Fi name." : nil
        if let problem { if survey == nil { state.trouble = nil }; state.note = problem; push(); return }
        // The phone knows its place only in the house that is open on it, even if that one was closed or deleted here.
        if newHouse == nil, let p = phoneHouse, p.id != house?.id {
            do { try keep(p); onSaved?(nil) } catch { state.note = "Could not open the scan that is open on the phone: \(error.localizedDescription)"; push(); return }
        }
        // Only now that the new recording is sure to start may the old one go.
        if let s = survey {
            if resumes { settle(); guard save() else { push(); return } } else { guard undo(s) else { return }; draft = nil; leftover = false }
            survey = nil
        }
        var j = Joiner(); j.clock = joiner.clock; if solo { j.offset = .zero }; take += 1; joiner = j
        #if os(macOS)
        // The Mac may have joined another network since it opened.
        if !testing { ping(Pinger.router()) }
        #endif
        _ = pinger?.take()
        let stamp = Date().formatted(date: .abbreviated, time: .shortened)
        survey = Survey(name: "\(walkName.isEmpty ? "Walk" : walkName)\(target.map { " \($0) GHz" } ?? "")\(solo ? " (phone)" : ""), \(stamp)", house: newHouse ?? house!.id, ownNames: names)
        session = id; combined = newHouse != nil
        survey!.band = target; survey!.phone = solo ? true : nil; linkWas = nil
        earlier = nil
        if let newHouse, var old = library.lastWalk(house: newHouse, phone: solo) {
            survey = old.sealed(); earlier = survey; oldPath = old.path
        } else { oldPath = [] }
        // Access points stay put between walks unless marked again.
        if newHouse == nil { survey!.aps = library.walks(of: house!).first { !$0.aps.isEmpty }?.aps.map { AccessPoint(name: $0.name, p: $0.p) } ?? [] }
        lastOnline = uptime; hearFrom = uptime; state = WalkState(); state.walking = true; state.note = newHouse == nil ? solo ? "Walk slowly. Stop in each room to test the speed." : "Walk slowly. Stop in each room to scan." : "Recording Wi-Fi while you scan the house."
        push(); sendSpots()
    }

    private func sendSpots() { link.send(.spots(survey?.stops.map(\.p) ?? [])) }

    private func discard(since phone: Double, lost: Bool) {
        guard survey != nil, let cut = joiner.discard(since: phone) else { return }
        let cutShort = state.holdStill != nil
        take += 1; state.holdStill = nil; state.scanned = nil; pinger?.pause(state.paused)
        let had = (survey!.live.count, survey!.stops.count)
        survey!.discard(since: cut); survey!.path = oldPath + joiner.track.path(step: 0.25)
        state.note = "Threw away \(had.0 - survey!.live.count) readings and \(had.1 - survey!.stops.count) scans from that room."
        // Redoing a room is the user's choice, and settles whatever was missed in it.
        if !lost { state.trouble = nil }
        else if cutShort || had.1 > survey!.stops.count { missed("The phone lost its place. Once it finds it, go back to that spot and \(solo ? "test" : "scan") again.") }
        do { try library.save(survey!); leftover = false; state.unsaved = unsaved == nil ? nil : true; onSaved?(survey!.id) } catch { leftover = true; state.unsaved = true; state.note = "Could not save: \(error.localizedDescription)" }
        push(); sendSpots()
    }

    private func end() {
        guard survey != nil, state.holdStill == nil else { return }
        settle()
        // Keep recording state until it is safely on disk. The phone, or the user, asks again.
        guard save() else { push(); return }
        let d = joiner.dropped
        let keep = survey!.live.count + survey!.stops.count + (survey!.heard?.count ?? 0) > 0, homeless = library.house(survey!.house) == nil
        if keep, !solo, let s = survey, s.house == phoneHouse?.id { link.send(.walk(s)) }
        survey = nil; leftover = false; state.walking = false; state.offline = nil; state.trouble = nil
        if !keep { warn("Nothing was recorded.", "The phone never knew where it was\(solo ? ", or it was not on Wi-Fi" : ""). Do this walk again.") }
        if state.paused { state.paused = false; pinger?.pause(false) }
        state.note = !keep ? nil
            : homeless ? "Saved, but the house scan was not finished, so there is no map for this walk."
            : d > 40 ? "Saved. \(d) readings were skipped because the phone lost its place." : "Saved."
        push()
    }

    private func settle() {
        for s in joiner.drain(now: uptime) {
            survey?.live.append(s)
            if let r = s.rssi { link.send(.orb(p: s.p!, rssi: r, rtt: s.rtt)) }
        }
        let h = joiner.drainHeard(now: uptime), had = survey?.heard ?? []; if !h.isEmpty { survey?.heard = had + h }
        survey?.path = oldPath + joiner.track.path(step: 0.25)
    }

    /// The warning goes away by itself. Nobody should have to tap it while carrying a laptop.
    private func warn(_ title: String, _ help: String) { state.note = nil; state.trouble = Trouble(title, help); troubleEnds = uptime + 6 }
    private func missed(_ help: String) { warn(solo ? "Speed test missed. Try again." : "Scan missed. Try again.", help) }

    private func scanHere() async {
        guard survey != nil, state.holdStill == nil, !state.paused else { return }
        if solo, speed == .off { state.note = "Speed tests are off."; push(); return }
        guard joiner.placed(since: uptime - 5) else { missed("The phone lost its place. Look around slowly, then \(solo ? "test" : "scan") again here."); push(); return }
        let begin = uptime, mine = take; state.trouble = nil; state.scanFrom = joiner.clock.offset.map { begin + $0 }
        holdEnds = uptime + radio.scanLasts + speed.lasts; state.holdLeft = Int(holdEnds - uptime)
        settle()
        let plan = ScanStep.plan([speed.lasts, radio.scanLasts, 0.8])
        func enter(_ i: Int) { state.step = plan[i]; stepBegan = uptime }
        var test = SpeedTest.Outcome()
        let through = radio.accessPoint
        // Cancelling, or redoing the room, while this waits hands the state to someone else.
        var stale: Bool { mine != take || survey == nil }
        if speed != .off { enter(0); state.holdStill = solo ? "Speed test" : "Step 1 of 2: speed test"; push(); test = await SpeedTest.run(speed, server: server) }
        guard !stale else { return }
        let down = test.mbps
        if !solo { enter(1); state.holdStill = "\(speed == .off ? "" : "Step 2 of 2: ")listening on 2.4, 5 and 6 GHz"; push() }
        pinger?.pause(true)
        let nets = await radio.scan()
        let end = uptime; lastScan = end
        guard !stale else { return }
        pinger?.pause(state.paused)
        var saved = false
        defer { if !stale { state.scanned = ScanResult(id: plan[0].id, saved: saved); state.holdStill = nil; push(); sendSpots() } }
        if solo, down == nil { missed(test.refused ? "The speed test server is busy. Wait a few minutes, then test again here." : "It did not finish. Check that Wi-Fi is on, then test again here."); return }
        guard let nets else { missed("The Mac heard nothing new. Stay here and scan again."); return }
        // Still busy until the scan has a place, so the walk cannot end without it.
        enter(2); state.holdStill = "Saving this spot"; holdEnds = uptime + 1; push()
        // Positions arrive a moment late, and tracking may need time to return. The scan is worth waiting for.
        var rest = PoseTrack.Rest.unknown
        for n in 0..<20 {
            if n == 2 { state.note = "Placing the scan. Hold the phone up and look around slowly."; push() }
            try? await Task.sleep(for: .seconds(0.5))
            guard !stale else { return }
            rest = joiner.rest(from: begin, to: end)
            if rest != .unknown { break }
        }
        if rest == .moved { missed("You moved during it. Stand still and \(solo ? "test" : "scan") again here."); return }
        guard case let .at(spot) = rest else { missed("The phone lost its place. Hold it up, stay here and \(solo ? "test" : "scan") again."); return }
        survey?.stops.append(Stop(p: spot.array, nets: nets, down: down, bssid: through, t: begin))
        state.note = solo ? "Saved: \(Int(down ?? 0)) Mbps." : speed != .off && down == nil ? "Scan saved, but \(test.refused ? "the speed test server is busy" : "the speed test did not work"). \(summary(nets, nil))" : "Scan saved. \(summary(nets, down))"
        saved = save()
    }

    /// The strongest reading of the user's own network on each band.
    private func summary(_ nets: [Network], _ down: Double?) -> String {
        var parts = ["2.4", "5", "6"].compactMap { b in
            nets.filter { $0.band == b && names.contains($0.ssid ?? "") }.map(\.rssi).max().map { "\(b) GHz: \($0) dBm" }
        }
        if let down { parts.append("\(Int(down)) Mbps") }
        return parts.isEmpty ? "Your network was not heard here." : parts.joined(separator: ", ")
    }

    /// A retry worked, so its error must not stay on screen.
    private func saved() {
        if state.unsaved == true, state.note?.hasPrefix("Could not save") == true { state.note = nil }
        state.unsaved = nil
    }

    @discardableResult private func save() -> Bool {
        do {
            if let h = unsaved { try keep(h); unsaved = nil; onSaved?(nil) }
            guard let s = survey, leftover || !s.live.isEmpty || !s.stops.isEmpty || s.heard?.isEmpty == false else { saved(); return true }
            try library.save(s); leftover = false; saved(); onSaved?(s.id); return true
        } catch { state.unsaved = true; state.note = "Could not save: \(error.localizedDescription) Nothing is lost yet. Free up space, then end the walk again."; return false }
    }

    private var cooling: Int { max(0, Int((radio.cooldown - (uptime - lastScan)).rounded(.up))) }
    private func tick() {
        ticks += 1
        if state.trouble != nil, uptime > troubleEnds { state.trouble = nil }
        if connected { pingID += 1; pings[pingID] = uptime; pings = pings.filter { $0.key > pingID - 10 }; link.send(.ping(id: pingID)) }
        if survey != nil, !state.paused { state.seconds += 1 }
        guard state.holdStill == nil else { lastOnline = uptime; settle(); state.holdLeft = max(1, Int(holdEnds - uptime)); push(); return }
        if survey == nil || state.paused { show(radio.read(pinger?.take() ?? ([], 0))) }
        if survey != nil {
            settle()
            if radio.onWiFi || state.paused { lastOnline = uptime }
            let off = uptime - lastOnline > 5 ? true : nil; if state.offline != off { state.offline = off }
        }
        // Also with no walk running, for a house that did not fit on the disk.
        if survey != nil || unsaved != nil, ticks % 6 == 0 { save() }
        push()
    }

    private func push() {
        if state.holdStill == nil { state.step = nil } else { state.step?.spent = uptime - stepBegan }
        state.samples = survey?.live.count ?? state.samples; state.stops = survey?.stops.count ?? state.stops
        if let l = survey?.live { state.counts = l.reduce(into: [:]) { if $1.rssi != nil { $0[$1.band, default: 0] += 1 } } }
        state.scanReadyIn = cooling
        state.wanted = target; state.session = survey == nil ? nil : session; state.house = survey?.house ?? phoneHouse?.id ?? house?.id
        state.rssi = signal?.rssi; state.band = signal?.rssi == nil ? nil : signal?.band; state.rtt = signal?.rtt
        // An older app on the other device only shows the note. A newer error in it matters more.
        var out = state
        if out.note == nil, let t = out.trouble { out.note = t.words }
        link.send(.state(out))
    }

    /// Changes when anything the map shows changes on disk. Nil while a scan is changing it in memory.
    func stamp() -> String? { draft == nil ? library.stamp() : nil }
    func index() -> Data { library.index(draft: draft, survey: survey?.house == draft?.id ? survey : nil) }

    /// Room and device names typed on the map.
    func rename(_ json: String) {
        struct Names: Decodable { var house: UUID, names: [RoomLabel] }
        struct Device: Decodable { var device, name: String }
        if let d = try? JSONDecoder().decode(Device.self, from: Data(json.utf8)) {
            do { try library.save(device: d.device, name: d.name) } catch { state.note = "Could not save the device name: \(error.localizedDescription)" }
            return
        }
        guard let n = try? JSONDecoder().decode(Names.self, from: Data(json.utf8)) else { return }
        do { try library.save(names: n.names, house: n.house) } catch { state.note = "Could not save the room name: \(error.localizedDescription)" }
    }
}
