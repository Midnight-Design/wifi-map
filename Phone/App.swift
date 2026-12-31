import ARKit
import RoomPlan
import SwiftUI

@main
struct WiFiMapPhoneApp: App {
    @StateObject private var t: Tracker
    @StateObject private var map: WarmMap
    init() { let t = Tracker(); _t = StateObject(wrappedValue: t); _map = StateObject(wrappedValue: WarmMap(walk: t.recorder)) }
    var body: some Scene {
        WindowGroup {
            Group { switch t.mode { case .home: Home(t: t, walk: t.recorder, map: map); case .scan: Scan(t: t); case .walk: WalkScreen(t: t) } }
                .overlay(alignment: .top) { if t.mode == .home { ZStack(alignment: .top) { Color.clear; Warnings(t: t) }.padding(.horizontal).animation(.easeOut(duration: 0.5), value: t.state.trouble).allowsHitTesting(false) } }
                .preferredColorScheme(.dark)
                .onChange(of: t.mode) { _, m in if m != .home { map.drop() } }
        }
    }
}

struct Big: View {
    let title: String, action: () -> Void
    init(_ t: String, _ a: @escaping () -> Void) { title = t; action = a }
    var body: some View { Button(action: action) { Text(title).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }.buttonStyle(.borderedProminent) }
}

struct WalkScreen: View {
    @ObservedObject var t: Tracker
    @State private var naming = false
    @State private var name = "Access point"
    var body: some View {
        ZStack(alignment: .bottom) {
            LiveView(t: t).ignoresSafeArea()
            Target(t: t)
            VStack(spacing: 10) {
                if t.linked { SignalLine(s: t.state) }
                if t.state.walking { BandCounts(s: t.state) }
                if t.state.offline == true { OffWiFi() } else if t.solo { ClearBand() }
                if t.solo { MacWaiting(t: t) }
                if t.state.holdStill != nil { HoldStill(s: t.state) }
                else if !t.placed {
                    if t.lost { Looking(t: t) { t.chooseAgain() } } else { Text(t.hint.isEmpty ? "Finding your place" : t.hint).font(.headline).multilineTextAlignment(.center) }
                    if t.canUseMarkers { Button("Use a printed marker instead") { t.useMarkers() }.buttonStyle(.bordered) }
                }
                if t.hot { Label("The phone is hot. Pause and let it cool.", systemImage: "thermometer.high") }
                if let m = t.state.remark ?? t.message { Text(m).font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary) }
                if !t.linked { Label("Connect to your Mac with a cable", systemImage: "cable.connector") }
                if t.linked, t.state.walking {
                    Text("\(clock(t.state.seconds)), \(t.state.samples) readings, \(t.state.stops) \(t.solo ? "speed test" : "scan")\(t.state.stops == 1 ? "" : "s")").monospacedDigit()
                    // During a scan the target needs this room, and marking an access point can wait.
                    if t.state.holdStill == nil {
                        if t.placed, !t.state.paused { Missed(t: t) }
                        Button(t.state.paused ? "Resume" : "Pause") { t.setPaused(!t.state.paused) }.buttonStyle(.bordered)
                        if t.canScan { Big(t.solo ? "Test speed here" : t.state.scanReadyIn > 0 ? "Scan here (ready in \(t.state.scanReadyIn) s)" : "Scan here") { t.send(.scanHere) }.disabled(t.state.scanReadyIn > 0 || t.state.paused) }
                        HStack { Button("Mark access point") { naming = true }.disabled(!t.placed); Spacer(); Button("End walk") { t.send(.endWalk) } }.buttonStyle(.bordered)
                    }
                } else if t.linked { Big("Start walk") { t.clearOrbs(); t.send(.startWalk) }.disabled(!t.placed) }
            }.padding().frame(maxWidth: .infinity).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)).overlay(alignment: .top) { ScanBar(s: t.state).padding(.horizontal, 16) }.warnings(t).padding()
        }
        .overlay(alignment: .topTrailing) { MiniMap(t: t).frame(width: 150, height: 150).clipShape(RoundedRectangle(cornerRadius: 14)).padding() }
        .overlay { if t.choosing { RoomChooser(places: t.places, pick: { t.lookFor($0) }, cancel: { t.cancelChoosing() }) } }
        .overlay(alignment: .topLeading) { if !t.state.walking, !t.choosing { Button("Done") { t.goHome() }.buttonStyle(.bordered).padding() } }
        .alert("Hold the phone next to the access point", isPresented: $naming) { TextField("Name", text: $name); Button("Mark") { t.markAccessPoint(name) }; Button("Cancel", role: .cancel) {} }
    }
}

/// Where to walk next, so no part of the house has to be guessed.
struct Missed: View {
    @ObservedObject var t: Tracker
    var body: some View {
        if let g = t.gaps.first {
            let more = t.gaps.count - 1, far = max(1, Int(g.distance.rounded()))
            Label("Not measured yet: \(g.room.map { "near the \($0.lowercased())" } ?? "a spot"), \(g.upstairs ? "upstairs" : g.downstairs ? "downstairs" : "\(far) m away")\(more > 0 ? ", and \(more) more" : "")", systemImage: "figure.walk")
                .font(.callout).multilineTextAlignment(.center)
        } else if let c = t.coverage, c.share > 0.5 { Label("No big gaps left\(t.mode == .walk ? "" : " in the finished rooms").", systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary) }
    }
}

struct LiveView: UIViewRepresentable {
    let t: Tracker
    var active = true
    func makeUIView(context: Context) -> ARSCNView { let v = ARSCNView(); v.scene = t.scene; v.session = t.session; v.session.delegate = t; return v }
    func updateUIView(_ v: ARSCNView, context: Context) { v.isHidden = !active }
}
