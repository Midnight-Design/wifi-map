import SurveyKit
import SwiftUI

/// Shown the first time either app opens, and from "How it works" after that.
struct Guide: View {
    let done: () -> Void
    private struct Step: Identifiable { let icon: String, title: String, text: String; var id: String { title } }

    #if os(macOS)
    private let steps = [
        Step(icon: "cable.connector", title: "Connect the iPhone", text: "Use a cable. Unlock the phone, tap Trust, and open WiFi Map on it."),
        Step(icon: "location", title: "Allow location access", text: "macOS hides Wi-Fi names without it. Your location is never used or saved."),
        Step(icon: "house", title: "Scan the house from the phone", text: "Carry the open laptop in one hand and the phone in the other. Finish one room at a time, and stand still during each 14 second Wi-Fi scan."),
        Step(icon: "wifi", title: "Fill in one band at a time", text: "The Mac reads its connected band 4 times a second, and the others only when you stop. For full detail, give each band its own Wi-Fi name on your access point, pick the band under Options, join that name, and walk. Then choose All walks together above the map."),
        Step(icon: "arrow.triangle.swap", title: "See where devices switch", text: "Diamonds on the map mark each change of band or access point. Roaming lists them with the signal before and after."),
    ]
    #else
    private let steps = [
        Step(icon: "laptopcomputer.and.iphone", title: "Use a Mac if you can", text: "Plugged into a Mac running WiFi Map, you get signal on every band and your neighbors' networks. Without one, this phone maps lag, dropouts and speed. Signal needs a short setup."),
        Step(icon: "house", title: "Scan one room at a time", text: "Point at the walls and move slowly. Tap Finish this room, stand still for the Wi-Fi test, then walk to the next room. Do both floors in one go, and take the stairs slowly."),
        Step(icon: "figure.walk", title: "Walk again for more detail", text: "The scan is saved. Tap Add Wi-Fi readings any time and choose the room you are in."),
        Step(icon: "wifi", title: "Do one band at a time", text: "A phone uses one band at once and apps cannot choose it. Give each band its own Wi-Fi name on your access point, join one, pick that band here, and walk. The map joins the walks."),
        Step(icon: "arrow.triangle.swap", title: "See where it switches", text: "Diamonds on the map mark each change of band or access point. Without a Mac, this needs the signal setup."),
    ]
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("How it works").font(.largeTitle.bold())
                    ForEach(steps) { s in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: s.icon).font(.title2).foregroundStyle(.tint).frame(width: 34)
                            VStack(alignment: .leading, spacing: 3) { Text(s.title).font(.headline); Text(s.text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        }
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: done) { Text("Got it").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).padding(24)
        }
    }
}

struct BandPicker: View {
    @ObservedObject var walk: Walk
    var body: some View {
        Picker("Band to walk", selection: $walk.target) {
            Text("Whichever it joins").tag(String?.none)
            ForEach(["2.4", "5", "6"], id: \.self) { Text("\($0) GHz").tag(String?.some($0)) }
        }.pickerStyle(.menu)
    }
}

/// How much of each band this walk has, and a warning when the device is on the wrong one.
struct BandCounts: View {
    let s: WalkState
    var body: some View {
        if !s.counts.isEmpty {
            Text(["2.4", "5", "6"].compactMap { b in s.counts[b].map { "\(b) GHz: \($0)" } }.joined(separator: ", ") + (s.switches > 0 ? ", switched \(s.switches) time\(s.switches == 1 ? "" : "s")" : "")).font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
        if let w = s.wanted, let b = s.band, b != w {
            Label("On \(b) GHz, not \(w). Join the \(w) GHz name.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}
