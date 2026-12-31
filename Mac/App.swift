import SwiftUI
import SurveyKit
import WebKit

@main
struct WiFiMapApp: App {
    @StateObject private var walk = Walk(link: USBLink(), radio: Radio())
    @StateObject private var adapter = Adapter()
    @AppStorage("guideSeen") private var guideSeen = false
    var body: some Scene {
        Window("WiFi Map", id: "main") {
            HStack(spacing: 0) {
                Controls(walk: walk, adapter: adapter).frame(width: 236).background(Color(red: 0.047, green: 0.06, blue: 0.078)).overlay(alignment: .top) { ScanBar(s: walk.state) }
                MapView(walk: walk)
            }
            .frame(minWidth: 1080, minHeight: 680)
            .background(Color(red: 0.063, green: 0.078, blue: 0.098).ignoresSafeArea())
            .preferredColorScheme(.dark)
            .onAppear { adapter.onHeard = { [walk] in walk.hear($0) }; adapter.names = { [walk] in walk.names }; adapter.begin() }
            .sheet(isPresented: Binding(get: { !guideSeen }, set: { guideSeen = !$0 })) { Guide { guideSeen = true }.frame(width: 520, height: 620) }
        }
        .windowStyle(.hiddenTitleBar)
    }
}

struct Controls: View {
    @ObservedObject var walk: Walk
    @ObservedObject var adapter: Adapter
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Only what still needs doing. A finished checklist is clutter.
            if !walk.connected { todo("Plug in the iPhone", "Then open WiFi Map on it.", "cable.connector") }
            if walk.phoneAlone { todo("The iPhone is recording by itself", "It switches to this Mac when that walk ends, and the walk is copied here.", "iphone") }
            if walk.house == nil { todo("Scan the house", "Tap Start a new house scan on the iPhone.", "house") }
            if !walk.namesAllowed { todo("Allow location access", "macOS hides Wi-Fi names without it.", "location"); Button("Open Location Settings", action: walk.openLocationSettings) }
            if walk.houses.count > 1, let h = walk.house { Button { scans = true } label: { HStack { VStack(alignment: .leading, spacing: 1) { Text("House scan").font(.caption).foregroundStyle(.secondary); Text(h.title).lineLimit(1) }; Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }.contentShape(Rectangle()) }.buttonStyle(.plain).disabled(walk.state.walking).help("Show another house scan") }
            if walk.state.walking { active } else { setup }
            if let n = walk.state.note { Text(n).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            // The empty space, so a warning moves nothing.
            Color.clear.overlay(alignment: .bottom) {
                ZStack(alignment: .bottom) { Color.clear; if walk.state.walking, !walk.connected { WarningPill(text: "iPhone disconnected") } else { TroublePills(s: walk.state) } }.animation(.easeOut(duration: 0.5), value: walk.state.trouble)
            }
            AdapterStatus(adapter: adapter)
            if let s = walk.signal, let r = s.rssi {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(r) dBm").font(.title.weight(.semibold)).monospacedDigit()
                    Text("\(s.band) GHz, channel \(s.ch)" + (s.rtt.map { ", \(Int($0)) ms" } ?? "")).foregroundStyle(.secondary)
                }
            }
            Menu("More") { Button("My scans") { scans = true }; Button("Walks") { listing = true }; Button("How it works") { UserDefaults.standard.set(false, forKey: "guideSeen") }; Button("Print markers", action: walk.printMarkers); Button("Show files", action: walk.showFiles); if adapter.stage != .absent { Toggle("Use the USB Wi-Fi adapter", isOn: $adapter.enabled) }; Divider(); Text(Version.text) }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary)
        }.padding(18)
        .sheet(isPresented: $listing) { WalkList(walk: walk, open: { walk.onSaved?($0); listing = false }, close: { listing = false }).frame(width: 460, height: 520) }
        .sheet(isPresented: $scans) { ScanList(walk: walk, open: { walk.open($0); scans = false }, delete: { walk.delete($0) }, close: { scans = false }).frame(width: 460, height: 520) }
    }

    @State private var options = false
    @State private var listing = false
    @State private var scans = false
    private var setup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { walk.run(.startWalk) } label: { Text("Start walk").frame(maxWidth: .infinity) }.controlSize(.large).buttonStyle(.borderedProminent)
            DisclosureGroup("Options", isExpanded: $options) { fields.padding(.top, 8) }.foregroundStyle(.secondary)
        }.onAppear { options = walk.ownNames.isEmpty }
    }
    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("Walk name", $walk.walkName)
            BandPicker(walk: walk)
            field("Your Wi-Fi names, separated by commas", $walk.ownNames)
            Picker("Speed test at stops", selection: $walk.speed) { ForEach(SpeedSource.allCases) { Text($0.label).tag($0) } }.pickerStyle(.menu)
            if walk.speed == .internet { Text("Downloads up to about 150 MB at each stop.").font(.caption).foregroundStyle(.secondary) }
            if walk.speed == .iperf { field("iperf3 server address", $walk.server) }
        }
    }

    private var active: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let h = walk.state.holdStill {
                VStack(alignment: .leading, spacing: 2) { Text("Hold still").font(.headline); Text(h).foregroundStyle(.secondary) }
            } else if !walk.tracking {
                Label("Phone has lost its place", systemImage: "exclamationmark.triangle").font(.headline)
            }
            if walk.state.offline == true { Label("Off Wi-Fi. If this is not a dead spot, join it again.", systemImage: "wifi.slash").fixedSize(horizontal: false, vertical: true) }
            Text(Duration.seconds(walk.state.seconds).formatted(.time(pattern: .minuteSecond))).font(.title2.weight(.semibold)).monospacedDigit()
            Text("\(walk.state.samples) readings, \(walk.state.stops) scans").monospacedDigit()
            BandCounts(s: walk.state)
            Button { walk.run(.scanHere) } label: {
                Text(walk.state.scanReadyIn > 0 ? "Scan here (ready in \(walk.state.scanReadyIn) s)" : "Scan here").frame(maxWidth: .infinity)
            }.controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.space, modifiers: [])
                .disabled(walk.state.holdStill != nil || walk.state.scanReadyIn > 0 || walk.state.paused)
            Button { walk.run(walk.state.paused ? .resume : .pause) } label: { Text(walk.state.paused ? "Resume" : "Pause").frame(maxWidth: .infinity) }.controlSize(.large).disabled(walk.state.holdStill != nil)
            Button { walk.run(.endWalk) } label: { Text("End walk").frame(maxWidth: .infinity) }.controlSize(.large).disabled(walk.state.holdStill != nil)
        }
    }

    private func field(_ title: String, _ v: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) { Text(title).font(.caption).foregroundStyle(.secondary); TextField(title, text: v).labelsHidden().textFieldStyle(.roundedBorder) }
    }
    private func todo(_ title: String, _ help: String, _ icon: String) -> some View {
        Label { VStack(alignment: .leading) { Text(title); Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
            icon: { Image(systemName: icon).foregroundStyle(.secondary) }
    }
}

struct MapView: NSViewRepresentable {
    let walk: Walk
    func makeCoordinator() -> MapFiles { MapFiles(index: { [walk] in walk.index() }, onNames: { [walk] in walk.rename($0) }) }
    func makeNSView(context: Context) -> WKWebView { MapPage.view(walk, context.coordinator) }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
