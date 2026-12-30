import RoomPlan
import SurveyKit
import SwiftUI

struct Home: View {
    @ObservedObject var t: Tracker
    @ObservedObject var walk: Walk
    @AppStorage("guideSeen") private var guideSeen = false
    @State private var confirm = false
    @State private var sheet: Sheet?
    @State private var next: Sheet?
    enum Sheet: Identifiable, Hashable { case map(UUID?), walks, signal, guide; var id: Self { self } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("WiFi Map").font(.largeTitle.bold())
                status
                if let m = t.message { Text(m).foregroundStyle(.secondary) }
                if RoomCaptureSession.isSupported { VStack(alignment: .leading, spacing: 18) { scan }.disabled(t.waiting) } else { Text("Room scanning needs an iPhone Pro with LiDAR.").font(.headline) }
                if t.hasMap {
                    HStack(spacing: 12) {
                        tile("Map", "map") { sheet = .map(nil) }
                        tile("Walks", "list.bullet") { sheet = .walks }
                    }
                }
                if t.solo { options.disabled(t.waiting) }
                Button("How it works") { sheet = .guide }
            }.padding(24)
        }
        .onAppear { if !guideSeen { sheet = .guide } }
        .fullScreenCover(item: $sheet, onDismiss: { if let n = next { next = nil; sheet = n } }) { s in
            switch s {
            case let .map(id): MapScreen(walk: walk, id: id)
            case .walks: WalkList(walk: walk, open: { next = .map($0); sheet = nil }, close: { sheet = nil; t.look() })
            case .signal: SignalSetup(walk: walk) { sheet = nil }
            case .guide: Guide { guideSeen = true; sheet = nil }
            }
        }
        .confirmationDialog(t.house == nil ? "Start over? The rooms of the unfinished scan are thrown away." : "Replace the current house? Earlier walks are kept but only show with the house they were made in.", isPresented: $confirm, titleVisibility: .visible) {
            Button("Scan house and Wi-Fi together", role: .destructive) { t.beginTogether() }
            Button("Scan the house only", role: .destructive) { t.beginScan() }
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
        if t.house == nil, !t.unfinished { Text((t.solo ? "" : "Hold the phone in one hand and the open laptop in the other. ") + "Scan one room at a time, on every floor, in one go.").foregroundStyle(.secondary) }
        if t.unfinished {
            Text("A scan was cut short. Its finished rooms are saved.").foregroundStyle(.secondary)
            Big("Continue the scan") { t.continueScan(wifi: true) }
        }
        if t.house != nil {
            if !t.unfinished { Big("Walk") { t.beginWalk() }; Button("Add more rooms") { t.continueScan(wifi: true) }.frame(maxWidth: .infinity) }
            Button("Scan house again") { confirm = true }.frame(maxWidth: .infinity)
        } else if t.unfinished {
            Button("Start over") { confirm = true }.frame(maxWidth: .infinity)
        } else {
            Big("Scan house and Wi-Fi together") { t.beginTogether() }
            Button("Scan the house only") { t.beginScan() }.frame(maxWidth: .infinity)
        }
    }
    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            HStack { Text("Band to walk"); Spacer(); BandPicker(walk: walk).labelsHidden() }
            if PhoneRadio.hasSix, walk.target != nil { Text("5 and 6 GHz share some channel numbers. On those, the app trusts this choice, so make sure you joined the right name.").font(.callout).foregroundStyle(.secondary) }
            Toggle("Speed tests", isOn: Binding(get: { walk.speed != .off }, set: { walk.speed = $0 ? .internet : .off }))
            if walk.speed != .off { Text("Downloads up to 100 MB at each stop, over Wi-Fi only.").font(.callout).foregroundStyle(.secondary) }
            Button("Set up signal strength") { sheet = .signal }
            Divider()
        }
    }
    private func tile(_ title: String, _ icon: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Label(title, systemImage: icon).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }.buttonStyle(.bordered)
    }
}

/// iOS hides signal from apps but not from Shortcuts, so the user builds the bridge once.
struct SignalSetup: View {
    @ObservedObject var walk: Walk
    let close: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var adding = false
    /// Made and signed by `make phone`. Missing when that Mac could not sign it.
    private let file = Bundle.main.url(forResource: "Wi-Fi signal", withExtension: "shortcut", subdirectory: "Shortcut")
    private let quick = [
        "Tap Add the shortcut, choose Shortcuts, then tap Add Shortcut.",
        "Open Control Center, hold an empty spot, tap Add a Control, then Shortcut, and pick Wi-Fi signal. The Action button works too.",
        "Run it from there now. Allow what it asks, once.",
    ]
    private let byHand = [
        "In Shortcuts, make a new shortcut and name it Wi-Fi signal.",
        "Add Repeat and set it to 5000 times. Put the next four actions inside it.",
        "Add Get Network Details three times. Set them to RSSI, Channel Number and BSSID.",
        "Add Record Wi-Fi Reading from WiFi Map. Fill RSSI, Channel Number and BSSID with those three results.",
        "Add the shortcut to Control Center or the Action button, then run it from there now.",
    ]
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
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let l = PhoneRadio.shared.last, live = l.map { ProcessInfo.processInfo.systemUptime - $0.t < 5 } ?? false
                        Label(live ? "Working: \(l!.rssi) dBm" : "When it runs, the reading shows here.", systemImage: live ? "checkmark.circle.fill" : "circle.dotted").font(.headline).foregroundStyle(live ? .green : .secondary)
                    }
                    Text("On a walk, start the walk here first, then run the shortcut from Control Center so this app stays open. It stops by itself about two minutes after a walk ends.").font(.callout).foregroundStyle(.secondary)
                    if file != nil { DisclosureGroup("Make it by hand instead") { steps(byHand).padding(.top, 12) } }
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }
        }
        .sheet(isPresented: $adding) { if let file { ShareFile(file: file).presentationDetents([.medium, .large]) } }
        .onAppear { PhoneRadio.shared.keepAlive(600) }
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
