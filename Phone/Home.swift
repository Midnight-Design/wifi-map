import RoomPlan
import SurveyKit
import SwiftUI

struct Home: View {
    @ObservedObject var t: Tracker
    @ObservedObject var walk: Walk
    @ObservedObject var map: WarmMap
    @AppStorage("guideSeen") private var guideSeen = false
    @State private var confirm = false
    @AppStorage("autoStart") private var autoStart = PhoneRadio.AutoStart.unknown
    @AppStorage("signalOn") private var signalOn = true
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    /// What to do once the shortcut has started and this app is in front again. The camera must
    /// not be on during that hop, or the phone would lose its place.
    @State private var pending: (() -> Void)?
    @State private var left = false
    @State private var trying = false
    @State private var sheet: Sheet?
    @State private var next: Sheet?
    enum Sheet: Identifiable, Hashable { case map(UUID?), walks, scans, signal, guide; var id: Self { self } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("WiFi Map").font(.largeTitle.bold())
                status
                if t.solo, signalOn, autoStart == .unknown || autoStart == .tried {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(autoStart == .unknown ? "Walks record lag and speed. For signal strength too, add a shortcut once." : "The signal shortcut did not start by itself. Tap below, then Start it. If you get stuck in Shortcuts, delete WiFi Map signal there and add it again.").foregroundStyle(.secondary)
                        Button("Set up signal strength") { sheet = .signal }.buttonStyle(.bordered)
                    }
                }
                if let m = t.message { Text(m).foregroundStyle(.secondary) }
                if RoomCaptureSession.isSupported { VStack(alignment: .leading, spacing: 18) { scan }.disabled(t.waiting) } else { Text("Room scanning needs an iPhone Pro with LiDAR.").font(.headline) }
                if t.solo { options.disabled(t.waiting) }
                Button("How it works") { sheet = .guide }
                Text(Version.text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }.padding(24)
        }
        .onAppear { if !guideSeen { sheet = .guide }; if t.house != nil { map.warm() } }
        .onChange(of: t.house != nil) { _, has in if has { map.warm() } }
        .onChange(of: scene) { _, now in
            guard pending != nil else { return }
            if now == .background { left = true } else if now == .active, left { resume() }
        }
        .fullScreenCover(item: $sheet, onDismiss: { if let n = next { next = nil; sheet = n } }) { s in
            switch s {
            case let .map(id): MapScreen(map: map, id: id)
            case .walks: WalkList(walk: walk, open: { next = .map($0); sheet = nil }, close: { sheet = nil })
            case .scans: ScanList(walk: walk, open: { if t.open($0) { next = .map(nil) }; sheet = nil }, delete: { t.delete($0) }, close: { sheet = nil }, busy: t.state.walking, rename: { t.name($0, as: $1) })
            case .signal: SignalSetup(walk: walk) { sheet = nil }
            case .guide: Guide { guideSeen = true; sheet = nil }
            }
        }
        .confirmationDialog(t.unfinished ? "Start a new house scan? The unfinished scan is thrown away. Finished scans stay." : "Start a new house scan? It is saved beside the others in My scans.", isPresented: $confirm, titleVisibility: .visible) {
            Button("Rooms and Wi-Fi together", role: t.unfinished ? .destructive : nil) { withSignal { t.beginTogether() } }
            Button("Rooms only", role: t.unfinished ? .destructive : nil) { withSignal { t.beginScan() } }
        }
    }

    private func withSignal(_ go: @escaping () -> Void) {
        guard pending == nil else { return }
        guard t.solo, signalOn, autoStart == .works || autoStart == .worthTrying, !PhoneRadio.shared.live else { return go() }
        pending = go; left = false; PhoneRadio.shared.keepAlive()
        if autoStart == .worthTrying { autoStart = .tried }
        PhoneRadio.shared.beforeStart(); trying = true
        openURL(PhoneRadio.start) { if !$0 { resume() } }
        // In case the hop never happens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if !left { resume() } }
    }
    private func resume() {
        guard let go = pending else { return }
        pending = nil; go()
        guard trying else { return }
        trying = false
        Task { @MainActor in
            for _ in 0..<20 where PhoneRadio.shared.verdict == nil { try? await Task.sleep(for: .seconds(1)) }
            PhoneRadio.autoStart = PhoneRadio.shared.verdict ?? .tried
        }
    }

    private var status: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(t.solo ? "Using this phone alone" : "Mac connected")
                Text(t.solo ? "Maps lag, dropouts and speed. Plug into a Mac running WiFi Map for signal on every band." : "The Mac records signal on every band.").font(.callout).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: t.solo ? "iphone" : "checkmark.circle.fill").foregroundStyle(t.solo ? Color.accentColor : .green) }
    }
    @ViewBuilder private var scan: some View {
        if t.unfinished {
            item("Continue the scan", "A scan was cut short. Its finished rooms are saved.", "arrow.clockwise", main: true) { withSignal { t.continueScan(wifi: true) } }
        }
        item("Start a new house scan", "Measures your rooms and Wi-Fi, one room at a time." + (t.solo ? "" : " Hold the phone in one hand and the open laptop in the other."), "viewfinder", main: t.house == nil && !t.unfinished) { confirm = true }
        if let h = t.house {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) { Text("Open scan").font(.callout).foregroundStyle(.secondary); Text(h.title).font(.title3.bold()) }.padding(.top, 6)
                item("See the map", "Wi-Fi in 3D, room by room.", "map") { sheet = .map(nil) }
                if t.canWalk {
                    item("Add Wi-Fi readings", "Walk through this house again. Start in any room you scanned.", "figure.walk") { withSignal { t.beginWalk() } }
                    if !t.unfinished { item("Add more rooms", "Scan rooms that are missing.", "plus.square") { withSignal { t.continueScan(wifi: true) } } }
                } else { Text("This phone no longer has the camera views of this scan, so nothing can be added to it.").font(.callout).foregroundStyle(.secondary) }
                item("Walks", "Rename, share or delete recordings of this scan.", "list.bullet") { sheet = .walks }
            }
        }
        if !walk.houses.isEmpty { item("My scans", "\(walk.houses.count) saved. Open, rename or delete one.", "square.stack") { sheet = .scans } }
    }
    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack { Text("Band to walk"); Spacer(); BandPicker(walk: walk).labelsHidden() }
            if PhoneRadio.hasSix, walk.target != nil { Text("5 and 6 GHz share some channel numbers. On those, the app trusts this choice, so make sure you joined the right name.").font(.callout).foregroundStyle(.secondary) }
            Toggle("Speed tests", isOn: Binding(get: { walk.speed != .off }, set: { walk.speed = $0 ? .internet : .off }))
            if walk.speed != .off { Text("Downloads up to about 150 MB at each stop, over Wi-Fi only.").font(.callout).foregroundStyle(.secondary) }
            if autoStart != .unknown { Toggle("Record signal strength", isOn: $signalOn) }
            if autoStart == .works || autoStart == .worthTrying || !signalOn { Button("Signal strength setup") { sheet = .signal } }
            Divider()
        }
    }
    /// One action, with what it does.
    private func item(_ title: String, _ help: String, _ icon: String, main: Bool = false, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).frame(width: 32).foregroundStyle(main ? Color.white : Color.accentColor)
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(help).font(.callout).foregroundStyle(main ? Color.white.opacity(0.85) : Color.secondary).multilineTextAlignment(.leading) }
                Spacer(minLength: 0)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(main ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.white.opacity(0.07)), in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// iOS hides signal from apps but not from Shortcuts, so the user builds the bridge once.
struct SignalSetup: View {
    @ObservedObject var walk: Walk
    let close: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var adding = false
    /// Made and signed by `make phone`. Missing when that Mac could not sign it.
    private let file = Bundle.main.url(forResource: "WiFi Map signal", withExtension: "shortcut", subdirectory: "Shortcut")
    private let quick = [
        "Tap Add the shortcut, choose Shortcuts, then tap Add Shortcut.",
        "Come back here and tap Start it. Allow what it asks, once.",
    ]
    private let byHand = [
        "In Shortcuts, make a new shortcut and name it WiFi Map signal.",
        "Add Open App and choose WiFi Map. Then add Repeat, set it to 100000 times, and put the next four actions inside it.",
        "Add Get Network Details three times. Set them to RSSI, Channel Number and BSSID.",
        "Add Record Wi-Fi Reading from WiFi Map. Fill RSSI, Channel Number and BSSID with those three results.",
        "Come back here and tap Start it. Allow what it asks, once.",
    ]
    @AppStorage("autoStart") private var autoStart = PhoneRadio.AutoStart.unknown
    private var ready: Bool { autoStart == .works }
    @AppStorage("signalOn") private var on = true
    @State private var started = false
    @State private var leftThere = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Signal strength").font(.title2.bold()); Spacer(); Button("Done", action: close) }.padding(20)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("iOS does not let apps read signal strength, but it lets Shortcuts. This shortcut passes it along while you walk. You set it up once.").foregroundStyle(.secondary)
                    if file != nil {
                        steps(quick)
                        Button { adding = true } label: { Text("Add the shortcut").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.borderedProminent)
                    } else {
                        steps(byHand)
                        Button("Open Shortcuts") { openURL(URL(string: "shortcuts://create-shortcut")!) }.buttonStyle(.borderedProminent)
                    }
                    Button { started = true; leftThere = false; on = true; if ready { autoStart = .tried }; PhoneRadio.shared.beforeStart(); PhoneRadio.shared.keepAlive(600); openURL(PhoneRadio.start) } label: { Text("Start it").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.bordered)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let live = PhoneRadio.shared.live
                        Label(live ? "Working: \(PhoneRadio.shared.last!.rssi) dBm" : "When it runs, the reading shows here.", systemImage: live ? "checkmark.circle.fill" : "circle.dotted").font(.headline).foregroundStyle(live ? .green : .secondary)
                    }
                    Text(ready ? "All set. The app starts it before each walk. Shortcuts shows for a moment, then this app comes back."
                         : leftThere ? "It works, but it left you in Shortcuts. Delete WiFi Map signal there, then add it again here."
                         : "Tap Start it once, even if it already runs. After that the app starts it before each walk by itself.").font(.callout).foregroundStyle(.secondary)
                    if file != nil { DisclosureGroup("Make it by hand instead") { steps(byHand).padding(.top, 12) } }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $adding) { if let file { ShareFile(file: file).presentationDetents([.medium, .large]) } }
        .onAppear { PhoneRadio.shared.keepAlive(600) }
        // Only once our own Start worked is it safe to start it unasked.
        .onDisappear { check() }
        .task { while !Task.isCancelled { check(); try? await Task.sleep(for: .seconds(1)) } }
    }
    private func check() {
        guard started, let v = PhoneRadio.shared.verdict else { return }
        started = false; autoStart = v; leftThere = v == .tried
    }
    private func steps(_ list: [String]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, s in HStack(alignment: .top, spacing: 12) { Text("\(i + 1)").font(.headline).monospacedDigit().foregroundStyle(.tint); Text(s) } }
        }
    }
}

/// iOS adds a shortcut only when the user confirms it in the Shortcuts app, and this is the way to hand it one.
struct ShareFile: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [file], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}
