import RoomPlan
import SurveyKit
import SwiftUI

func clock(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

/// Signal where the user is standing.
struct SignalLine: View {
    let s: WalkState
    var body: some View {
        if s.rssi == nil, let ms = s.rtt { Text("\(Int(ms)) ms to the router").font(.headline).monospacedDigit() }
        if let r = s.rssi {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(r) dBm").font(.title2.bold()).monospacedDigit()
                Text(r >= -55 ? "Strong" : r >= -67 ? "Good" : r >= -75 ? "Weak" : "Very weak").font(.headline)
                Text("\(s.band ?? "?") GHz" + (s.rtt.map { ", \(Int($0)) ms" } ?? "")).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}

/// Channel numbers that 5 and 6 GHz share leave the band open until the user says.
struct ClearBand: View {
    /// The shortcut needs a few seconds to get going.
    @State private var since = Date.now
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { c in
            if c.date.timeIntervalSince(since) > 10, UserDefaults.standard.bool(forKey: "signalReady"), PhoneRadio.enabled, !PhoneRadio.shared.live { Label("No signal readings right now. Lag and speed still record.", systemImage: "wifi.exclamationmark").font(.callout).multilineTextAlignment(.center) }
            if PhoneRadio.shared.unclear { Label("Two bands share this channel number, so signal is not recorded. Choose Band to walk on the first screen.", systemImage: "questionmark.circle").font(.callout).multilineTextAlignment(.center) }
        }
    }
}

struct MacWaiting: View {
    @ObservedObject var t: Tracker
    var body: some View { if t.mac { Label("Mac connected. It takes over after this one, and gets a copy.", systemImage: "laptopcomputer").font(.callout).foregroundStyle(.secondary) } }
}

/// The words that go with the ring over the camera.
struct HoldStill: View {
    let s: WalkState
    var body: some View {
        Text("Hold still").font(.title.bold())
        Text(s.holdStill ?? "").multilineTextAlignment(.center)
    }
}

struct Scan: View {
    @ObservedObject var t: Tracker
    @State private var naming = false
    @State private var name = "Access point"
    @State private var ask: Ask?
    enum Ask: String, Identifiable { case redo, back, cancel; var id: String { rawValue } }

    var body: some View {
        ZStack(alignment: .bottom) {
            RoomView(t: t, phase: t.phase).ignoresSafeArea()
            // Apple's view swaps the camera for a finished model once a room ends, which
            // leaves nothing to walk by, so our own camera view covers it.
            LiveView(t: t, active: t.phase != .scanning && t.phase != .finishing).ignoresSafeArea()
            VStack(spacing: 10) { panel }
                .padding().frame(maxWidth: .infinity).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)).padding()
        }
        .overlay(alignment: .topLeading) {
            HStack {
                Button("Cancel") { ask = .cancel }.disabled(t.busy != nil)
                Button { t.setLight(!t.light) } label: { Image(systemName: t.light ? "flashlight.on.fill" : "flashlight.off.fill") }.accessibilityLabel(t.light ? "Turn light off" : "Turn light on")
            }.buttonStyle(.bordered).tint(.white).padding(6).background(.ultraThinMaterial, in: Capsule()).padding()
        }
        .overlay(alignment: .topTrailing) { MiniMap(t: t).frame(width: 150, height: 150).clipShape(RoundedRectangle(cornerRadius: 14)).padding() }
        .overlay { RingStage(s: t.state, shown: t.together && t.phase == .between) }
        .alert("Hold the phone next to the access point", isPresented: $naming) { TextField("Name", text: $name); Button("Mark") { t.markAccessPoint(name) }; Button("Cancel", role: .cancel) {} }
        .alert(title, isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } }), presenting: ask) { a in
            Button(a == .cancel ? "Throw away everything" : "Throw away and rescan", role: .destructive) {
                switch a { case .redo: t.redoRoom(); case .back: t.backOneRoom(); case .cancel: t.cancelScan() }
            }
            Button("Keep scanning", role: .cancel) {}
        }
    }

    private var title: String {
        switch ask {
        case .redo: "Redo this room? Its walls and Wi-Fi readings are thrown away."
        case .back: "Go back to room \(t.rooms.count)? That room and this one are thrown away, with their Wi-Fi readings."
        default: "Cancel the whole scan? Every room from this sitting is thrown away."
        }
    }
    private var holding: Bool { t.together && t.state.holdStill != nil }

    @ViewBuilder private var panel: some View {
        HStack {
            Text(t.phase == .scanning ? "\(t.replacing.map { "Rescanning \(t.roomNames[$0])" } ?? "Room \(t.rooms.count + 1)"), \(clock(t.roomSeconds))" : "\(t.rooms.count) room\(t.rooms.count == 1 ? "" : "s") done").font(.headline)
            Spacer(); Text("Total \(clock(t.scanSeconds))").foregroundStyle(.secondary)
        }.monospacedDigit()
        if t.together { SignalLine(s: t.state); BandCounts(s: t.state); if t.solo { ClearBand() } }
        if t.solo { MacWaiting(t: t) }
        if t.hot { Label("The phone is hot. Pause between rooms and let it cool.", systemImage: "thermometer.high") }
        if t.together && !t.linked { Label("Cable unplugged. Wi-Fi is not recording. If you finish now, the Mac saves the walk when you plug in again.", systemImage: "cable.connector") }
        if t.tooDark && t.busy == nil {
            HStack { Label("Too dark to track well", systemImage: "moon.fill"); if !t.light { Button("Light on") { t.setLight(true) }.buttonStyle(.bordered) } }
        }
        if let p = t.saveProblem, t.busy == nil { Label(p, systemImage: "externaldrive.badge.exclamationmark").font(.headline).foregroundStyle(.orange) }
        if let b = t.busy { HStack { ProgressView(); Text(b).font(.headline) } }
        else {
            switch t.phase {
            case .scanning: scanning
            case .finishing: finishing
            case .between: if holding { HoldStill(s: t.state) } else { between }
            case let .failed(why): failed(why)
            case .finding:
                Text(t.rooms.isEmpty ? "Look around slowly to start again" : "Go back to a room you already scanned and look around slowly").font(.headline).multilineTextAlignment(.center)
                Text(t.phaseSeconds > 20 ? "Try standing where you finished the last room, facing the same way, with the lights as they were." : "This works best from the last doorway you walked through.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !t.rooms.isEmpty { done }
            case .steadying:
                Text("Steadying").font(.title3.bold())
                Text("\(t.hint.isEmpty ? "Hold the phone still" : t.hint). Point at furniture or pictures, not a blank wall. The room starts by itself.").multilineTextAlignment(.center)
                if t.phaseSeconds > 6 { Text("Still stuck? Step back into the doorway you came through.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                HStack { if t.phaseSeconds > 12 { Button("Match to a finished room") { t.matchToFinishedRoom() }; Spacer() }; done }.buttonStyle(.bordered)
            case .resetting: HStack { ProgressView(); Text("Starting over") }
            }
        }
    }

    private var done: some View { Button("All done") { Task { await t.finishHouse() } }.buttonStyle(.bordered).disabled(t.rooms.isEmpty) }

    @ViewBuilder private var finishing: some View {
        HStack { ProgressView(); Text("Building the room, \(t.phaseSeconds) s").font(.headline).monospacedDigit() }
        Text("Turning the camera data into straight walls, doors and windows." + (t.found.isEmpty ? "" : " Found \(t.found).")).font(.callout).multilineTextAlignment(.center)
        Text(t.phaseSeconds < 8 ? (t.together ? t.canScan ? "Next: a \(t.solo ? "speed test" : "Wi-Fi scan") here. Stay where you are." : "Next: walk to another room." : "This usually takes a few seconds.")
             : "Taking longer than usual. It stops by itself at \(Tracker.finishLimit) s, and then you can redo the room.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        if t.phaseSeconds >= 8 { Button("Redo room now") { ask = .redo }.buttonStyle(.bordered) }
    }

    @ViewBuilder private var scanning: some View {
        if t.scanPaused {
            Text("Paused").font(.title.bold())
            Text(t.together ? "Wi-Fi is not recording. The camera stays on so the phone keeps its place, so keep it pointed at the room." : "The camera stays on so the phone keeps its place, so keep it pointed at the room.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Big("Resume") { t.setPaused(false) }
        } else {
            Text(t.found.isEmpty ? "Point at the walls and move slowly around the room" : "Found \(t.found)").font(.callout).multilineTextAlignment(.center)
            if t.replacing == nil, let i = t.here { Text("You are in \(t.roomNames[i]), which is already scanned.").font(.headline).multilineTextAlignment(.center) }
            Big("Finish this room") { t.finishRoom() }
            if t.replacing != nil { Button("Keep the old walls") { t.keepOldWalls() }.buttonStyle(.bordered) }
            HStack {
                Button("Pause") { t.setPaused(true) }; Spacer()
                Button("Redo room") { ask = .redo }
                if t.canGoBack { Spacer(); Button("Back a room") { ask = .back } }
            }.buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var between: some View {
        if let n = t.together ? t.state.note : t.message { Text(n).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        if t.together, let m = t.message { Text(m).font(.callout).multilineTextAlignment(.center) }
        if !t.placed { Label(t.hint.isEmpty ? "Losing track. Slow down." : "\(t.hint). Losing track.", systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.orange).multilineTextAlignment(.center) }
        else { Text("Walking to the next room: go slowly, keep the camera facing forward, and pause in the doorway.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        if let i = t.here {
            Text("You are in \(t.roomNames[i])" + (t.together ? ", \(t.spotsHere) Wi-Fi spot\(t.spotsHere == 1 ? "" : "s") so far" : "")).font(.headline).multilineTextAlignment(.center)
        } else if t.placed { Text("This spot is not in a finished room").font(.headline) }
        if t.scanPaused { Big("Resume") { t.setPaused(false) } }
        else {
            if t.together, t.canScan {
                let wait = t.state.scanReadyIn
                Big(t.solo ? "Test speed here" : wait > 0 ? "Scan another spot (ready in \(wait) s)" : "Scan another spot") { t.send(.scanHere) }.disabled(wait > 0 || !t.linked)
            }
            Button { t.nextRoom() } label: { Text("Next room").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4) }.buttonStyle(.bordered)
        }
        HStack {
            if t.canGoBack { Button("Redo") { ask = .redo }; Spacer() }
            if !t.scanPaused { Button("Pause") { t.setPaused(true) }; Spacer() }
            Menu("More") {
                if let i = t.here { Button("Rescan the walls of \(t.roomNames[i])") { t.rescan(i) } }
                if t.together { Button("Mark access point") { naming = true } }
                Button(t.checkpoint == nil ? "Save a check spot" : "Measure drift") { t.toggleCheckpoint() }
            }
            Spacer(); done
        }.buttonStyle(.bordered).lineLimit(1).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func failed(_ why: String) -> some View {
        Text("This room did not finish").font(.title3.bold())
        Text(why + (t.rooms.isEmpty ? "" : " Your \(t.rooms.count) finished room\(t.rooms.count == 1 ? " is" : "s are") safe.")).multilineTextAlignment(.center)
        Big("Redo this room") { t.redoRoom() }
        if t.overlapping != nil { Button("It is in the right place, keep it") { t.keepOverlap() }.buttonStyle(.bordered) }
        if !t.rooms.isEmpty { HStack { Button("Back a room") { ask = .back }.disabled(!t.canGoBack); Spacer(); done }.buttonStyle(.bordered) }
    }
}

struct RoomView: UIViewRepresentable {
    let t: Tracker
    let phase: Tracker.Phase
    func makeCoordinator() -> Delegate { Delegate(t) }
    func makeUIView(context: Context) -> RoomCaptureView {
        let v = RoomCaptureView(frame: .zero, arSession: t.session)
        v.delegate = context.coordinator
        v.captureSession.delegate = context.coordinator
        return v
    }
    func updateUIView(_ v: RoomCaptureView, context: Context) {
        let c = context.coordinator, scanning = phase == .scanning
        guard c.running != scanning else { return }
        c.running = scanning; c.wanted = phase == .finishing
        // Keeping the AR session alive between rooms is what keeps them aligned.
        if scanning { v.captureSession.run(configuration: .init()) } else { v.captureSession.stop(pauseARSession: false) }
    }
    static func dismantleUIView(_ v: RoomCaptureView, coordinator c: Delegate) {
        v.delegate = nil; v.captureSession.delegate = nil
        if c.running { v.captureSession.stop(pauseARSession: false) }
    }

    @objc(WiFiMapRoomDelegate) final class Delegate: NSObject, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
        weak var t: Tracker?; var running = false
        /// False when the room is being thrown away, so its result is never built.
        var wanted = false
        init(_ t: Tracker) { self.t = t }
        required init?(coder: NSCoder) { nil }
        func encode(with coder: NSCoder) {}

        private func tell(_ f: @escaping @MainActor (Tracker) -> Void) { Task { @MainActor [weak t] in if let t { f(t) } } }

        func captureView(shouldPresent d: CapturedRoomData, error: Error?) -> Bool {
            if let error { tell { $0.roomFailed(error) } }
            return error == nil && wanted
        }
        func captureView(didPresent r: CapturedRoom, error: Error?) { tell { if let error { $0.roomFailed(error) } else { $0.roomDone(r) } } }
        func captureSession(_ s: RoomCaptureSession, didUpdate r: CapturedRoom) { tell { $0.roomUpdate(r) } }
        func captureSession(_ s: RoomCaptureSession, didProvide i: RoomCaptureSession.Instruction) { tell { $0.roomAdvice(i) } }
        // The session can end by itself, for example in the dark, without the view reporting it.
        func captureSession(_ s: RoomCaptureSession, didEndWith d: CapturedRoomData, error: Error?) { if let error { tell { $0.roomFailed(error) } } }
    }
}

/// The ring over the camera. Once it closes, its dot lands on the small map, whose middle is where the user stands.
struct RingStage: View {
    let s: WalkState
    var shown = true
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { g in
            RingHost(s: s, shown: shown, stays: still ? 1.3 : 1.7) { ring, now in
                let map = CGPoint(x: g.size.width - 16 - 75, y: 16 + 75), wide = g.size.width > g.size.height
                let size = min(180, g.size.height * 0.4)
                // Between the small map and the panel in portrait. In landscape the panel fills the screen, and only its left side has no words.
                let home = wide ? CGPoint(x: 24 + size / 2, y: 64 + size / 2) : CGPoint(x: g.size.width / 2, y: 182 + size / 2)
                let age = ring.phase == .saved && !still ? now - ring.ended - ScanRing.closing : 0
                let x = min(1, max(0, (age - 0.6) / 0.4)), go = x * x * (3 - 2 * x), landed = min(1, max(0, (age - 1) / 0.35))
                ZStack {
                    RingFace(ring: ring, now: now, size: size, onCamera: true)
                        .scaleEffect(1 - 0.94 * go).opacity(landed > 0 ? 0 : 1)
                        .position(x: home.x + (map.x - home.x) * go, y: home.y + (map.y - home.y) * go - 30 * sin(.pi * go))
                    if landed > 0 { Circle().stroke(RingFace.mint, lineWidth: 3 * (1 - landed)).frame(width: 12 + 60 * landed).position(map) }
                }
            }
        }.allowsHitTesting(false)
    }
}
