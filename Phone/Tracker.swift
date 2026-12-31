import ARKit
import AVFoundation
import RoomPlan
import SceneKit
import SurveyKit
import UIKit

/// Owns the one AR session that scanning and walking share. Sharing it is what
/// makes the walk line up with the house without any manual alignment.
@MainActor
final class Tracker: NSObject, ObservableObject, ARSessionDelegate {
    enum Mode { case home, scan, walk }
    @Published var mode = Mode.home
    /// Whether readings are being taken, by the Mac or by this phone.
    var linked: Bool { solo || mac }
    @Published var mac = false
    /// Recording on this phone alone. Fixed for as long as a scan or walk is open.
    @Published var solo = true { didSet { if solo != oldValue { state = WalkState(); loop.onChange?(solo) } } }
    /// This phone has walks of its own to show.
    @Published var hasMap = false
    @Published var state = WalkState()
    @Published var house: House?
    @Published var rooms: [ScannedRoom] = [] { didSet { outline() } }
    /// Which finished room the phone is in, from its position.
    @Published var here: Int?
    @Published var spotsHere = 0
    /// Parts of the house this recording has not been near yet, nearest first.
    @Published private(set) var gaps: [Coverage.Gap] = []
    private(set) var coverage: Coverage?
    private var walked: [(t: Double, p: SIMD3<Float>)] = [], lastGaps = 0.0, covered: UUID?
    /// This recording gets signal readings, so only those count and not every place the phone has been.
    private var signal = false
    /// Set while a finished room's walls are being scanned again.
    @Published var replacing: Int?
    private(set) var roomNames: [String] = []
    private var floors: [[FloorShape]] = []
    @Published var phase = Phase.scanning { didSet { if phase != oldValue { phaseStart = ProcessInfo.processInfo.systemUptime; phaseSeconds = 0 } } }
    /// How long the current step has been running.
    @Published var phaseSeconds = 0
    /// What the scanner has recognised in this room so far.
    @Published var found = ""
    private var phaseStart = 0.0, pausedAt = -99.0
    static let finishLimit = 25
    @Published var scanPaused = false
    @Published var scanSeconds = 0
    @Published var roomSeconds = 0
    @Published var tooDark = false
    @Published var light = false
    var spots: [[Float]] = []
    private(set) var liveWalls: [Surface] = []
    private(set) var roomStart = 0.0
    private var scanTime = 0.0, roomTime = 0.0, lastTick = 0.0, lastDark = -99.0, lastDraft = 0.0, steady = 0.0
    private var lastMap: ARWorldMap?, mustFind = false
    private var seen: (t: Double, m: simd_float4x4)?, lastFrame = 0.0, lastSave = 0.0
    private var resume: (saved: SavedScan?, map: ARWorldMap, id: UUID)?
    private var before: SavedScan?, beforeMap: Data?, base: House?, oldRooms = 0
    @Published var overlapping: CapturedRoom?
    /// The house did not fit on the phone. Shown until it is saved.
    @Published var saveProblem: String?
    /// A scan was cut short and can be continued.
    @Published var unfinished = false
    @Published var placed = false
    /// Set while the Mac is away in the middle of recording, or before it saved. New each time, so each is felt once.
    @Published var cut: UUID?
    /// The phone lost its place in the middle of a scan, and must recognise a finished room to go on.
    @Published var jumped = false
    let aiming = Aiming()
    @Published var hint = ""
    @Published var busy: String?
    @Published var message: String?
    @Published var checkpoint: SIMD3<Float>?
    @Published var hot = false
    @Published var markersSeen = 0
    /// Recording Wi-Fi during the room scan.
    @Published var together = false
    /// `sitting` names this one recording to whichever device records it.
    private var houseID = UUID(), sitting = UUID(), clock: Timer?
    /// Waiting for the recorder to agree to a scan. Nothing may change recorder meanwhile.
    @Published var waiting = false
    /// A finished or cancelled scan the recorder has not confirmed, kept across restarts because
    /// the cable may be out when the user taps All done.
    private struct Owed: Codable { var session: UUID, cancel: Bool, solo: Bool }
    private var owed: [Owed] = UserDefaults.standard.data(forKey: "owed").flatMap { try? JSONDecoder().decode([Owed].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(owed), forKey: "owed") }
    }
    private var joined = 0.0, reminded = 0.0
    private let mapQueue = DispatchQueue(label: "map")
    /// Changes whenever the saved map stops belonging to the scan in progress.
    private var mapTake = 0

    let session = SteadySession()
    let scene = SCNScene()
    private let link = Link(), loop = Loop(), routers = RouterWatch()
    private(set) lazy var recorder = Walk(link: loop, radio: PhoneRadio.shared)
    private var pending: [Pose] = [], history: [Pose] = [], seq = Int(ProcessInfo.processInfo.systemUptime * 100)
    private var lastPose = 0.0, lastOrb: SIMD3<Float>?
    private var camera: simd_float4x4?
    /// Turns this session's coordinates into the house's.
    private var fix = matrix_identity_float4x4
    /// Whether this session's coordinates are known to match the house.
    private var aligned = false
    private var normal = false
    private var markers: [String: [Float]] = [:]
    private var lastMarker: [String: Double] = [:]
    private lazy var pictures: Set<ARReferenceImage> = Set((0..<MarkerArt.count).map {
        let r = ARReferenceImage(MarkerArt.image($0), orientation: .up, physicalWidth: MarkerArt.width); r.name = MarkerArt.name($0); return r
    })
    private let dir = URL.applicationSupportDirectory
    /// Named after its house, so no house can ever be paired with the map of another.
    private func mapFile(_ house: UUID) -> URL { dir.appending(path: "\(house).map") }
    /// The map of a scan in progress, kept apart from the finished house.
    private var draftMap: URL { dir.appending(path: "draft.map") }

    override init() {
        super.init()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        house = read("house.json")
        // Where the map was kept before it was named after its house.
        if let house { try? FileManager.default.moveItem(at: dir.appending(path: "world.map"), to: mapFile(house.id)) }
        markers = read("markers.json") ?? [:]
        unfinished = (read("rooms.json") as SavedScan?).map { !$0.done } ?? false
        session.delegate = self
        link.onChange = { [weak self] up in
            guard let self else { return }
            mac = up; if !up, !solo { cut = owesMac || mode != .home && (together || state.walking) ? UUID() : nil; state = WalkState() }; if up { cut = nil }
            joined = now
            if waiting, !solo, !up { finish(cancel: true); giveUp("The cable came out before the scan started. Try again.") }
            if up { greet() }; settle()
            if up { link.send(.alone(solo)) }
        }
        link.onMessage = { [weak self] m in
            guard let self else { return }
            if case let .ping(id) = m { return link.send(.pong(id: id, phone: now)) }
            // Walks from the Mac are welcome at any time. Everything else would disturb one in progress here.
            switch m {
            case let .walk(s): if (try? recorder.library.merge(s)) == true { look(); recorder.onSaved?(nil) }
            case let .names(h, n): if recorder.library.names(h) == nil, (try? recorder.library.save(names: n, house: h)) != nil { recorder.onSaved?(nil) }
            default: if !solo { receive(m) }
            }
        }
        loop.onReply = { [weak self] m in guard let self, solo else { return }; receive(m) }
        recorder.onTarget = { PhoneRadio.shared.wanted = $0 }
        loop.onChange?(true); if let house { loop.deliver(.house(house)) }
        look()
        link.start()
    }

    private func tell(_ m: PhoneMessage) { if solo { loop.deliver(m) } else { link.send(m) } }
    /// Gives a newly connected Mac what this phone has.
    private func greet() {
        link.send(.hello(device: UIDevice.current.model))
        guard let house else { return }
        link.send(.house(house)); for w in recorder.library.walks(of: house) where w.id != recorder.recording && w.phone == true { link.send(.walk(w)) }
    }
    /// Uses the Mac when there is one. Never changes partway, or one walk would be split across two devices.
    private func settle() { 
        guard mode == .home, !waiting, !owed.contains(where: \.solo), solo == mac else { return }
        solo = !mac
        if solo { if let house { loop.deliver(.house(house)) } } else { link.send(.alone(false)); greet() }
    }
    func look() { hasMap = house.map { !recorder.library.walks(of: $0).isEmpty } ?? false }
    private func listen() { if solo { PhoneRadio.shared.keepAlive(); routers.start { [weak self] in self?.recorder.ping($0) } } }

    private func read<T: Decodable>(_ n: String) -> T? { (try? Data(contentsOf: dir.appending(path: n))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    @discardableResult private func write<T: Encodable>(_ v: T, _ n: String) -> Bool { (try? JSONEncoder().encode(v).write(to: dir.appending(path: n), options: .atomic)) != nil }

    private func receive(_ m: MacMessage) {
        switch m {
        case let .ping(id): tell(.pong(id: id, phone: ProcessInfo.processInfo.systemUptime))
        case let .resume(after): pending = history.filter { $0.seq > after }; flush()
        case let .state(s):
            // The recorder began a moment before its word got here.
            if s.holdStill != nil, state.holdStill == nil || s.scanFrom != state.scanFrom { let since = s.scanFrom ?? now; aiming.begin(history.reversed().prefix { $0.t >= since }.reversed().filter(\.ok).map(\.p.vec3)) }
            state = s; follow(s)
            if solo, mode != .home { PhoneRadio.shared.keepAlive() }
            // The Mac can pause too. Ignore updates that were sent before our own tap arrived.
            if together, scanPaused != s.paused, now - pausedAt > 2 { scanPaused = s.paused }
            // The Mac may refuse, so the scan only opens once it is recording.
            if waiting, s.answering == sitting {
                if s.walking, s.session == sitting { waiting = false; together = true; openScan(); startClock() } else { giveUp(s.note) }
            }
            // What this recorder is still owed. After a reconnection, let the last positions and the clock arrive first.
            let running = owed.first { $0.solo == solo && s.walking && $0.session == s.session }
            // Once a second: a failed save answers at once, and would otherwise be asked again at once.
            if let o = running, mode == .home, o.cancel || now - joined > 3, now - reminded > 1 { reminded = now; tell(.finish(session: o.session, cancel: o.cancel)) }
            if running != nil, mode == .home, let n = s.note, n.hasPrefix("Could not") { message = n }
            if solo || now - joined > 1 {
                let left = owed.filter { $0.solo != solo || $0.session == running?.session }
                if left.count < owed.count { if message?.hasPrefix("Could not") == true { message = nil }; owed = left; look(); settle() }
            }
        case let .spots(p): spots = p; for s in p where s.count == 3 { coverage?.visit(s.vec3) }
        case let .orb(p, rssi, _): orb(p.vec3, rssi)
            if !signal { signal = true; walked = []; if mode == .scan { coverRooms() } else if coverage != nil { cover(house) } }
            visited(p.vec3, now)
        case .walk, .names: break
        }
    }
    func send(_ c: Command) { tell(.command(c)) }

    // MARK: scan

    enum Phase: Equatable {
        case scanning, finishing, between
        /// The room ended badly. Everything before it is safe.
        case failed(String)
        /// Matching the camera to a room already scanned, so new rooms line up with it.
        case finding
        /// Tracking is shaky. Nothing is lost yet, so wait instead of starting over.
        case steadying
        case resetting
    }
    struct ScannedRoom: Codable { var room: CapturedRoom; var start: Double }
    /// Written after every room, so a crash or a flat battery costs one room at most.
    struct SavedScan: Codable { var house: UUID; var rooms: [ScannedRoom]; var done: Bool }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// The recorder is still on the last scan. Starting now would mix the two.
    private var closing: Bool {
        guard owed.contains(where: { $0.solo == solo }) else { return false }
        message = "Still saving the last scan. Try again in a few seconds."; return true
    }
    func beginScan() { guard !closing else { return }; together = false; listen(); houseID = UUID(); openScan() }
    func beginTogether() {
        guard !closing else { return }
        listen(); houseID = UUID(); ask()
    }
    private func ask() {
        let asked = UUID(); sitting = asked; waiting = true
        tell(.startTogether(house: houseID, session: asked))
        message = solo ? "Starting" : "Asking the Mac to start"
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, waiting, sitting == asked else { return }
            // It may have started with only the answer lost, so make sure it does not run on.
            finish(cancel: true)
            giveUp(solo ? "Recording did not start. Try again." : "The Mac app did not answer. Quit it, open it again, and try once more.")
        }
    }
    private func giveUp(_ why: String?) { waiting = false; resume = nil; message = why; routers.stop(); recorder.ping(nil); settle() }
    /// Ends the recording now, or as soon as the cable is back.
    private var owesMac: Bool { owed.contains { !$0.solo && !$0.cancel } }
    private func finish(cancel: Bool) { owed = owed.filter { $0.session != sitting } + [Owed(session: sitting, cancel: cancel, solo: solo)]; tell(.finish(session: sitting, cancel: cancel)) }
    func cancelScan() {
        if together { finish(cancel: true) }
        tell(.draft(nil))
        if let before { store(before) } else { try? FileManager.default.removeItem(at: scanFile) }
        // Behind any write still running, so the cancelled scan's map cannot land last.
        mapTake += 1
        mapQueue.sync { if let beforeMap { try? beforeMap.write(to: draftMap, options: .atomic) } else { try? FileManager.default.removeItem(at: draftMap) } }
        unfinished = before.map { !$0.done } ?? false
        endScan(); goHome()
    }

    private var scanFile: URL { dir.appending(path: "rooms.json") }
    private func store(_ s: SavedScan) { try? JSONEncoder().encode(s).write(to: scanFile, options: .atomic) }

    /// Picks up a saved or interrupted house. The phone must first recognise a finished room.
    func continueScan(wifi: Bool) {
        guard !closing else { return }
        var s: SavedScan? = read("rooms.json")
        // An unfinished scan has its own map, unless it only just began adding to the finished house.
        let own = s?.done == false ? try? Data(contentsOf: draftMap) : nil
        let data = own ?? (s?.done == false && s?.house != house?.id ? nil : house.flatMap { try? Data(contentsOf: mapFile($0.id)) })
        guard let map = data.flatMap({ try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: $0) }) else {
            message = "The phone has nothing saved to recognise this house by, so rooms cannot be added. Scan it again."; return
        }
        if let x = s, x.done, x.house != house?.id { s = nil }
        guard let id = s?.house ?? house?.id else { return }
        resume = (s, map, id)
        if wifi { listen(); houseID = id; ask() } else { together = false; houseID = id; openScan() }
    }

    private func openScan() {
        mapTake += 1
        rooms = []; base = nil; replacing = nil; overlapping = nil; saveProblem = nil; checkpoint = nil; message = nil; aligned = false; fix = matrix_identity_float4x4
        lastMap = nil; mustFind = false; jumped = false; seen = nil; oldRooms = 0; scanPaused = false; scanTime = 0; scanSeconds = 0; spots = []; walked = []; signal = false; mode = .scan
        // Rooms and maps are saved as they are made, so keep what was there in case of Cancel.
        before = read("rooms.json"); beforeMap = mapQueue.sync { try? Data(contentsOf: draftMap) }
        if let r = resume {
            resume = nil; lastMap = r.map
            // Without the original rooms, keep the finished house as it is and add beside it.
            if let s = r.saved, s.house == r.id { rooms = s.rooms } else { base = house }
            oldRooms = rooms.count; coverRooms(); mustFind = true; startClock(); sendDraft(); find()
        } else { try? FileManager.default.removeItem(at: scanFile); try? FileManager.default.removeItem(at: draftMap); session.restart(ARWorldTrackingConfiguration()); startRoom(); startClock() }
    }
    /// Alone, a stop is only a speed test.
    var canScan: Bool { !solo || recorder.speed != .off }
    /// Rooms from an earlier sitting stay: their Wi-Fi readings can no longer be told apart.
    var canGoBack: Bool { rooms.count > oldRooms }
    private func endScan() { together = false; clock?.invalidate(); clock = nil; liveWalls = []; setLight(false) }

    private func startRoom() {
        roomStart = now; roomTime = 0; roomSeconds = 0; liveWalls = []; found = ""; mustFind = false; jumped = false; saveProblem = nil; message = nil; phase = .scanning
        // Starting the camera switches the light off, so put it back.
        if light { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if let self, light { setLight(true) } } }
    }
    func nextRoom() {
        if mustFind { return find() }
        guard ready else { steady = 0; phase = .steadying; return }
        saveMap(); startRoom()
    }
    /// Scans a finished room's walls again. Its Wi-Fi readings stay, because they are placed by position.
    func rescan(_ i: Int) { replacing = i; nextRoom() }
    func keepOldWalls() { replacing = nil; liveWalls = []; phase = .between; sendDraft() }

    private func outline() {
        let plain = rooms.map { HouseBuilder.plain([$0.room], id: houseID) }
        floors = plain.map(\.floors)
        var used: [String: Int] = [:]
        roomNames = plain.enumerated().map { i, h in
            guard let n = h.rooms.first?.name else { return "Room \(i + 1)" }
            used[n, default: 0] += 1; return used[n]! > 1 ? "\(n) \(used[n]!)" : n
        }
        here = nil; coverRooms()
    }
    /// Only the rooms of this sitting: where the user went in an earlier one is no longer known.
    private func coverRooms() {
        let r = rooms.dropFirst(oldRooms); cover(mode == .scan && !r.isEmpty ? HouseBuilder.plain(r.map(\.room), id: houseID) : nil)
    }
    /// Starts the list of missed places over for this house, keeping where readings were taken.
    private func cover(_ h: House?) {
        var c = h.map { Coverage($0) }; for w in walked { c?.visit(w.p) }; for s in spots where s.count == 3 { c?.visit(s.vec3) }
        coverage = c; lastGaps = 0; if c == nil, !gaps.isEmpty { gaps = [] }
    }
    /// A reading was taken here.
    private func visited(_ p: SIMD3<Float>, _ t: Double) {
        guard mode != .home else { return }
        if let l = walked.last, simd_distance(l.p, p) < 0.2 { return }
        walked.append((t, p)); coverage?.visit(p)
    }
    /// The recorder says which walk this is, whoever started it.
    private func follow(_ s: WalkState) {
        guard mode == .walk, s.walking, let id = s.session, id != covered else { return }
        // Joined partway, as after a restart, it is not known where the user has been. Better no advice than wrong advice.
        covered = id; walked = []; spots = []; signal = false; cover(s.seconds > 5 ? nil : house)
    }
    private func visit(_ p: Pose) {
        guard p.ok, mode == .walk ? state.walking : together else { return }
        // Without signal readings, lag is measured wherever the phone goes.
        if solo, !signal, state.rtt != nil, state.holdStill == nil, !state.paused, !scanPaused { visited(p.p.vec3, p.t) }
        guard p.t - lastGaps > 1 else { return }
        lastGaps = p.t; if let g = coverage?.gaps(from: p.p.vec3), g != gaps { gaps = g }
    }
    private func locate() {
        // Newest first: a doorway belongs to the room just finished.
        let i = me.flatMap { m in floors.indices.last { Placement.isIn(floors[$0], m.p) } }
        if here != i { here = i }
        let n = i.map { r in spots.filter { Placement.isIn(floors[r], $0.vec3) }.count } ?? 0
        if spotsHere != n { spotsHere = n }
    }

    func matchToFinishedRoom() { mustFind = true; find() }
    /// Keeps a room that was stopped for landing on another one.
    func keepOverlap() { guard let o = overlapping else { return }; overlapping = nil; accept(o) }

    func finishRoom() {
        phase = .finishing
        let start = roomStart
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(Self.finishLimit)) { [weak self] in
            guard let self, phase == .finishing, roomStart == start else { return }
            fail("Processing this room took too long.")
        }
    }

    func roomDone(_ r: CapturedRoom) {
        guard phase == .finishing else { return }
        guard !r.walls.isEmpty else { return fail("No walls were found.") }
        let others = floors.enumerated().filter { $0.offset != replacing }.flatMap(\.element) + (base?.floors ?? [])
        if Placement.overlap(HouseBuilder.plain([r], id: houseID).floors, on: others) > 0.5 {
            overlapping = r; mustFind = true
            return fail("This room landed on top of one you already scanned, so the phone probably lost its place.")
        }
        accept(r)
    }
    private func accept(_ r: CapturedRoom) {
        mustFind = false
        if let i = replacing, rooms.indices.contains(i) { rooms[i].room = r } else { rooms.append(ScannedRoom(room: r, start: roomStart)) }
        replacing = nil; liveWalls = []; phase = .between
        store(SavedScan(house: houseID, rooms: rooms, done: false)); unfinished = true
        saveMap(); sendDraft()
        if together, !scanPaused, canScan { send(.scanHere) }
    }

    func roomFailed(_ error: Error) {
        guard phase == .finishing || phase == .scanning else { return }
        let e = error as? RoomCaptureSession.CaptureError
        // After losing track, new positions may not match the rooms already scanned.
        if e == .worldTrackingFailure { mustFind = true }
        fail(e == .deviceTooHot ? "The phone is too hot. Let it cool for a few minutes."
            : e == .exceedSceneSizeLimit ? "That room is too large for one scan. Do it in two parts."
            : now - lastDark < 20 ? "It was too dark for the camera to keep track of the room."
            : e == .worldTrackingFailure ? "The camera lost track of the room. Move more slowly." : error.localizedDescription)
    }
    private func fail(_ why: String) { liveWalls = []; phase = .failed(why) }

    /// Throws away the current or most recent room with its Wi-Fi readings, and scans it again.
    func redoRoom() {
        overlapping = nil
        if phase == .between || phase == .steadying { guard canGoBack, let last = rooms.popLast() else { return }; restart(from: last.start) } else { restart(from: roomStart) }
    }
    /// Throws away the room in progress and the finished one before it.
    func backOneRoom() { overlapping = nil; replacing = nil; guard canGoBack, let last = rooms.popLast() else { return }; restart(from: last.start) }

    private func restart(from t: Double) {
        discard(since: t); checkpoint = nil; liveWalls = []; phase = .resetting
        if rooms.isEmpty { try? FileManager.default.removeItem(at: scanFile) } else { store(SavedScan(house: houseID, rooms: rooms, done: false)) }
        // Lets the scanner stop before it starts again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, mode == .scan, phase == .resetting else { return }
            nextRoom()
        }
    }
    private func discard(since t: Double, lost: Bool = false) {
        pending.removeAll { $0.t >= t }; history.removeAll { $0.t >= t }
        walked.removeAll { $0.t >= t }; spots = []; coverRooms()   // the recorder sends the stops it kept
        if together { tell(.discard(since: t, session: sitting, lost: lost)) }
        sendDraft()
    }

    /// Whether the camera still knows where it is relative to the rooms already scanned.
    private var ready: Bool {
        guard !mustFind, let f = session.currentFrame, now - f.timestamp < 1 else { return false }
        if case .normal = f.camera.trackingState { return true }
        return false
    }
    private func find() {
        let c = ARWorldTrackingConfiguration(); c.initialWorldMap = rooms.isEmpty && base == nil ? nil : lastMap
        if !(rooms.isEmpty && base == nil), lastMap == nil { return fail("The phone cannot match this to the rooms already scanned. Finish the house with what you have, or cancel and start again.") }
        steady = 0; seen = nil; replacing = nil; phase = .finding
        session.restart(c)
    }
    /// Only while the position is trusted: a map saved after a restart would teach the phone the wrong place.
    private func saveMap() {
        guard ready else { return }
        lastSave = now; let take = mapTake
        session.getCurrentWorldMap { [weak self] m, _ in
            guard let m else { return }
            DispatchQueue.main.async {
                guard let self, self.mode == .scan, !self.mustFind, self.mapTake == take else { return }
                self.lastMap = m
                let file = self.draftMap
                self.mapQueue.async { if let d = try? NSKeyedArchiver.archivedData(withRootObject: m, requiringSecureCoding: true) { try? d.write(to: file, options: .atomic) } }
            }
        }
    }

    func roomUpdate(_ r: CapturedRoom) {
        guard phase == .scanning else { return }
        liveWalls = HouseBuilder.surfaces(r)
        let f = Self.count(r); if found != f { found = f }
        if now - lastDraft > 3 { sendDraft() }
    }
    private static func count(_ r: CapturedRoom) -> String {
        [(r.walls.count, "wall"), (r.doors.count + r.openings.count, "doorway"), (r.windows.count, "window"), (r.objects.count, "object")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: ", ")
    }
    func roomAdvice(_ i: RoomCaptureSession.Instruction) { if i == .turnOnLight { lastDark = now } }
    private func sendDraft() {
        lastDraft = now
        guard linked else { return }
        var h = HouseBuilder.plain(rooms.map(\.room), id: houseID); h.surfaces += liveWalls
        if let base { h.surfaces += base.surfaces; h.floors += base.floors; h.rooms += base.rooms }
        if !h.surfaces.isEmpty { tell(.draft(h)) }
    }

    func setPaused(_ p: Bool) { scanPaused = p; pausedAt = now; if together || mode == .walk { send(p ? .pause : .resume) } }

    func setLight(_ on: Bool) {
        light = on
        guard let d = AVCaptureDevice.default(for: .video), d.hasTorch, (try? d.lockForConfiguration()) != nil else { return }
        d.torchMode = on ? .on : .off; d.unlockForConfiguration()
    }

    /// RoomPlan may take over the session's delegate while it scans, so read the
    /// position on a timer instead of waiting to be told.
    private func startClock() {
        clock?.invalidate(); lastTick = now
        clock = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.scanTick() } }
    }
    private func scanTick() {
        guard mode == .scan else { return }
        let dt = now - lastTick; lastTick = now
        if !scanPaused, phase == .scanning || phase == .between { scanTime += dt; if phase == .scanning { roomTime += dt } }
        if Int(now - phaseStart) != phaseSeconds { phaseSeconds = Int(now - phaseStart) }
        if Int(scanTime) != scanSeconds { scanSeconds = Int(scanTime) }
        if Int(roomTime) != roomSeconds { roomSeconds = Int(roomTime) }
        guard let f = session.currentFrame, now - f.timestamp < 1 else { if placed { placed = false }; return }
        if let l = f.lightEstimate, l.ambientIntensity < 150 { lastDark = now }
        let dark = now - lastDark < 3; if tooDark != dark { tooDark = dark }
        var normal = false; if case .normal = f.camera.trackingState { normal = true }
        let h = Self.hint(f.camera.trackingState); if hint != h { hint = h }
        if phase == .finding {
            // A scanner that is still stopping reruns the session without the saved map, and
            // tracking then looks fine in the wrong place. Ask again until the map sticks.
            if !(rooms.isEmpty && base == nil), (session.configuration as? ARWorldTrackingConfiguration)?.initialWorldMap == nil { return find() }
            steady = normal ? steady + dt : 0
            if steady > 1, rooms.isEmpty, base == nil { startRoom() }
            else if steady > 1 { mustFind = false; jumped = false; seen = nil; phase = .between; message = "Found your place. Tap Next room when you are in it." }
        } else if phase == .steadying {
            steady = normal ? steady + dt : 0
            if steady > 0.7 { nextRoom() }
        }
        watch(f, normal)
        // The doorway you just walked through is the best place to be recognised again.
        if phase == .between, normal, now - lastSave > 8, f.worldMappingStatus == .mapped || f.worldMappingStatus == .extending { saveMap() }
        // Positions taken while lost would land in the wrong place.
        let ok = normal && !mustFind && phase != .finding
        if placed != ok { placed = ok }
        camera = f.camera.transform
        locate()
        record(f.timestamp, f.camera.transform, ok)
    }

    /// Catches coordinates that restarted behind our back, whatever the cause: a
    /// position that jumps, or a camera that was interrupted long enough to have moved.
    private func watch(_ f: ARFrame, _ normal: Bool) {
        guard phase != .finding, !mustFind else { seen = nil; return }
        if seen == nil { lastFrame = f.timestamp }
        defer { if normal { seen = (f.timestamp, f.camera.transform) } }
        guard let s = seen, f.timestamp > s.t else { return }
        let gap = f.timestamp - s.t
        // After a pause in the camera, ARKit either picks up where it was or starts again at zero.
        let p = f.camera.transform.position
        let stalled = f.timestamp - lastFrame > 2 && normal && simd_length(p) < 0.3 && simd_distance(p, s.m.position) > 1
        lastFrame = f.timestamp
        guard stalled || (normal && gap < 3 && Placement.jumped(s.m, f.camera.transform, seconds: gap)) else { return }
        // Readings since the last good position may be misplaced.
        discard(since: s.t, lost: true); mustFind = true
        if phase == .scanning || phase == .finishing {
            fail(stalled ? "The camera was interrupted, so the phone no longer knows where it is." : "The phone lost its place partway through this room.")
        } else { jumped = true; find() }
    }

    func finishHouse() async {
        let was = [.between, .steadying, .finding].contains(phase) ? phase : .between
        if phase != .between, phase != .steadying, phase != .finding { discard(since: roomStart) }
        let good = ready, list = rooms.map(\.room)
        busy = list.count == 1 ? "Building the house" : "Step 1 of 3: joining \(list.count) rooms and lining up shared walls"
        let r = await HouseBuilder.build(list, id: houseID, base: base)
        busy = "Step 2 of 3: saving what the phone needs to find its place next time"
        var map: ARWorldMap?
        if good { map = await withCheckedContinuation { k in session.getCurrentWorldMap { m, _ in k.resume(returning: m) } } }
        map = map ?? lastMap
        mapTake += 1
        busy = solo ? "Step 3 of 3: saving the house" : "Step 3 of 3: sending the house to the Mac"
        // Everything that needs space comes before the house itself, so a full disk leaves the old house in place.
        let kept: Bool = mapQueue.sync {
            let done = dir.appending(path: "rooms.done"), file = mapFile(houseID)
            defer { try? FileManager.default.removeItem(at: done) }
            guard write(SavedScan(house: houseID, rooms: rooms, done: true), "rooms.done") else { return false }
            if let map {
                guard let d = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true), (try? d.write(to: file, options: .atomic)) != nil else { return false }
            }
            return write(r.house, "house.json") && rename(done.path, scanFile.path) == 0
        }
        guard kept else {
            replacing = nil; overlapping = nil; liveWalls = []
            busy = nil; phase = was; saveProblem = "The house could not be saved. Free up space on the phone, then tap All done again. Your rooms are safe."; return
        }
        // Marker positions belonged to the old coordinate system.
        markers = [:]; try? FileManager.default.removeItem(at: dir.appending(path: "markers.json"))
        saveProblem = nil
        if let old = house?.id, old != houseID { try? FileManager.default.removeItem(at: mapFile(old)) }
        house = r.house; try? FileManager.default.removeItem(at: draftMap); unfinished = false; tell(.house(r.house)); if !solo { loop.deliver(.house(r.house)) }
        busy = nil
        message = (r.merged ? "House saved." : "House saved. Apple could not merge the rooms, so shared walls may appear twice.")
            + (map == nil ? " Do your walk now: the phone could not save enough detail to find its place later." : "")
        let walked = together
        if walked { flush(); finish(cancel: false) }
        endScan(); aligned = good
        if walked { goHome() } else { beginWalk() }
    }

    func toggleCheckpoint() {
        guard let p = session.currentFrame?.camera.transform.position else { return }
        if let c = checkpoint { message = String(format: "Drift: %.2f m. %@", simd_distance(c, p), simd_distance(c, p) < 0.5 ? "Good." : "Too much. Scan again more slowly, especially on the stairs."); checkpoint = nil }
        else { checkpoint = p; message = "Spot saved. Come back later, hold the phone in exactly the same place, and tap Measure drift." }
    }

    /// For the small map on the phone: this position in the house, and which way it faces.
    var me: (p: SIMD3<Float>, yaw: Float)? {
        guard placed, let camera else { return nil }
        let m = fix * camera, f = -SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        return (m.position, atan2(-f.x, -f.z))
    }
    var miniWalls: [Surface] { mode == .scan ? rooms.flatMap { HouseBuilder.surfaces($0.room) } + liveWalls + (base?.surfaces ?? []) : house?.surfaces ?? [] }

    // MARK: walk

    func beginWalk() { guard !closing else { return }; listen(); mode = .walk; scanPaused = false; if state.session == nil || state.session != covered { walked = []; spots = []; cover(nil) }; follow(state); UIApplication.shared.isIdleTimerDisabled = true; run(useMap: !aligned) }

    private func run(useMap: Bool) {
        let c = ARWorldTrackingConfiguration()
        c.detectionImages = pictures; c.maximumNumberOfTrackedImages = 1
        if useMap {
            fix = matrix_identity_float4x4; lastMarker = [:]
            let map = house.flatMap { try? Data(contentsOf: mapFile($0.id)) }.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: $0) }
            c.initialWorldMap = map
            session.restart(c)
        } else { session.run(c) }
    }
    /// When the saved view no longer matches, start fresh and wait for a marker.
    func useMarkers() {
        aligned = false; fix = matrix_identity_float4x4; lastMarker = [:]
        let c = ARWorldTrackingConfiguration(); c.detectionImages = pictures; c.maximumNumberOfTrackedImages = 1
        session.restart(c)
    }
    var canUseMarkers: Bool { !markers.isEmpty }

    func goHome() {
        // The Mac still has to save this walk, so the cable matters even after leaving.
        cut = !mac && owesMac ? cut ?? UUID() : nil
        mode = .home; session.pause(); aligned = false; placed = false; UIApplication.shared.isIdleTimerDisabled = false
        routers.stop(); recorder.ping(nil); settle()
        // The recorder saves the walk a moment after it is told to end.
        look(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.look() }
    }

    func markAccessPoint(_ name: String) {
        guard placed, let at = session.currentFrame?.camera.transform.position else { return }
        tell(.accessPoint(AccessPoint(name: name, p: fix.apply(at).array)))
    }

    // MARK: ARSession

    nonisolated func session(_ s: ARSession, didUpdate f: ARFrame) {
        let t = f.timestamp, m = f.camera.transform, st = f.camera.trackingState
        MainActor.assumeIsolated { frame(t, m, st) }
    }
    nonisolated func session(_ s: ARSession, didAdd a: [ARAnchor]) { MainActor.assumeIsolated { see(a) } }
    nonisolated func session(_ s: ARSession, didUpdate a: [ARAnchor]) { MainActor.assumeIsolated { see(a) } }
    nonisolated func session(_ s: ARSession, didFailWithError e: Error) { MainActor.assumeIsolated { placed = false; if mode == .scan { mustFind = true } else { message = e.localizedDescription } } }
    nonisolated func sessionShouldAttemptRelocalization(_ s: ARSession) -> Bool { true }

    private static func hint(_ st: ARCamera.TrackingState) -> String {
        switch st {
        case .normal: ""
        case .notAvailable: "Starting"
        case let .limited(r):
            switch r {
            case .excessiveMotion: "Slow down"
            case .insufficientFeatures: "Point at something with more detail"
            case .relocalizing: "Point at a spot you already scanned"
            default: "Look around slowly"
            }
        }
    }
    private func frame(_ t: Double, _ m: simd_float4x4, _ st: ARCamera.TrackingState) {
        camera = m
        var h = Self.hint(st)
        if case .normal = st { normal = true } else { normal = false }
        guard mode == .walk else { if hint != h { hint = h }; return }
        // Normal tracking after loading a saved map means ARKit recognised the house.
        if normal, !aligned, session.configuration.flatMap({ ($0 as? ARWorldTrackingConfiguration)?.initialWorldMap }) != nil { aligned = true }
        let ok = normal && aligned
        if normal, !aligned { h = markers.isEmpty ? "This house can no longer be recognised. Scan it again." : "Point at a printed marker" }
        if placed != ok { placed = ok }; if hint != h { hint = h }
        record(t, m, ok)
    }

    private func record(_ t: Double, _ m: simd_float4x4, _ ok: Bool) {
        guard t - lastPose >= 0.09 else { return }
        lastPose = t; seq += 1
        let p = Pose(seq: seq, t: t, p: fix.apply(m.position), ok: ok)
        pending.append(p); history.append(p); if history.count > 36_000 { history.removeFirst(6_000) }
        if pending.count >= 3 { flush() }
        follow(p, m); visit(p)
        let warm = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue; if hot != warm { hot = warm }
    }
    private func follow(_ p: Pose, _ m: simd_float4x4) {
        // Once it is saving, moving no longer matters.
        guard let h = state.holdStill, !h.hasPrefix("Saving") else { return }
        guard p.ok else { return aiming.lost() }
        var c = fix * m; c.columns.3 = SIMD4(p.p.vec3, 1)
        let way = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation
        let up = way == .landscapeRight ? c.columns.1 : way == .landscapeLeft ? -c.columns.1 : -c.columns.0
        aiming.follow(p.p.vec3, camera: c, top: SIMD3(up.x, up.y, up.z))
    }
    private func flush() { guard linked else { pending = []; return }; if !pending.isEmpty { tell(.poses(pending)); pending = [] } }

    private func see(_ anchors: [ARAnchor]) {
        guard mode == .walk, normal, let camera else { return }
        for case let a as ARImageAnchor in anchors where a.isTracked {
            guard let n = a.referenceImage.name, simd_distance(a.transform.position, camera.position) < 2 else { continue }
            let now = ProcessInfo.processInfo.systemUptime
            // One correction per visit, so the position does not jitter while you stand there.
            defer { lastMarker[n] = now }
            if now - (lastMarker[n] ?? -99) < 10 { continue }
            if let k = markers[n], let known = simd_float4x4(flat: k) {
                fix = aligned ? MarkerFix.shift(current: fix, known: known, seen: a.transform) : MarkerFix.full(known: known, seen: a.transform)
                aligned = true; message = "Position corrected at \(n)."
            } else if aligned {
                markers[n] = (fix * a.transform).flat; write(markers, "markers.json"); message = "Learned where \(n) is."
            }
            markersSeen = markers.count
        }
    }

    // MARK: live view

    private func orb(_ p: SIMD3<Float>, _ rssi: Int) {
        if let l = lastOrb, simd_distance(l, p) < 0.4 { return }
        lastOrb = p
        let g = SCNSphere(radius: 0.07), t = CGFloat(min(1, max(0, (Double(rssi) + 85) / 45)))
        g.firstMaterial?.lightingModel = .constant
        // Same blue scale as the map. Weak spots turn orange so they stand out in a room.
        g.firstMaterial?.diffuse.contents = rssi < -67 ? UIColor(red: 0.95, green: 0.45, blue: 0.19, alpha: 1) : UIColor(red: 0.84 * t, green: 0.3 + 0.61 * t, blue: 0.75 + 0.25 * t, alpha: 1)
        let n = SCNNode(geometry: g); n.simdPosition = fix.inverse.apply(p); scene.rootNode.addChildNode(n)
        if scene.rootNode.childNodes.count > 600 { scene.rootNode.childNodes.first?.removeFromParentNode() }
    }
    func clearOrbs() { scene.rootNode.childNodes.forEach { $0.removeFromParentNode() }; lastOrb = nil }
}

extension simd_float4x4 {
    init?(flat f: [Float]) {
        guard f.count == 16 else { return nil }
        self.init(SIMD4(f[0], f[1], f[2], f[3]), SIMD4(f[4], f[5], f[6], f[7]), SIMD4(f[8], f[9], f[10], f[11]), SIMD4(f[12], f[13], f[14], f[15]))
    }
}
