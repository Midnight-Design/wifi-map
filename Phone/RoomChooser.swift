import SurveyKit
import SwiftUI

/// "Which room are you in?", as a plan to tap and a list. The phone can only compare the camera with
/// one saved view at a time, so knowing the room makes finding the place much faster.
struct RoomChooser: View {
    let places: [Tracker.Place]
    let pick: (UUID?) -> Void, cancel: () -> Void
    /// Rooms on one storey, lowest first.
    private var storeys: [[Tracker.Place]] {
        var out: [(y: Float, rooms: [Tracker.Place])] = []
        for p in places.sorted(by: { height($0) < height($1) }) {
            if let l = out.last, height(p) - l.y < 1.2 { out[out.count - 1].rooms.append(p) } else { out.append((height(p), [p])) }
        }
        return out.map(\.rooms)
    }
    private func height(_ p: Tracker.Place) -> Float { p.floors.first?.pts.first?[1] ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Which room are you in?").font(.title2.bold()); Spacer(); Button("Cancel", action: cancel) }.padding(20)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Tap it on the plan or in the list. Turn the lights on as they were during the scan.").foregroundStyle(.secondary)
                    ForEach(Array(storeys.enumerated()), id: \.offset) { i, rooms in
                        VStack(alignment: .leading, spacing: 10) {
                            if storeys.count > 1 { Text(i == 0 ? "Lowest floor" : i == storeys.count - 1 ? "Top floor" : "Floor \(i + 1)").font(.headline) }
                            Plan(places: rooms, pick: pick).frame(height: 230).accessibilityHidden(true)
                            ForEach(rooms) { r in
                                Button { pick(r.id) } label: { HStack { Text(r.name); Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary) }.padding(.vertical, 6).contentShape(Rectangle()) }.buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                    Button { pick(nil) } label: { Text("Not sure, or another spot").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.bordered)
                    Text("The phone then tries every room in turn, which can take a few minutes.").font(.callout).foregroundStyle(.secondary)
                }.padding(.horizontal, 20).padding(.bottom, 24)
            }
        }.background(Color(red: 0.063, green: 0.078, blue: 0.098).ignoresSafeArea())
    }

    struct Plan: View {
        let places: [Tracker.Place], pick: (UUID?) -> Void
        var body: some View {
            GeometryReader { g in
                let pts = places.flatMap(\.floors).flatMap(\.pts), xs = pts.map { CGFloat($0[0]) }, zs = pts.map { CGFloat($0[2]) }
                let x0 = xs.min() ?? 0, z0 = zs.min() ?? 0, w = max(0.1, (xs.max() ?? 1) - x0), h = max(0.1, (zs.max() ?? 1) - z0)
                let k = min(g.size.width / w, g.size.height / h) * 0.96
                let at = { (p: [Float]) in CGPoint(x: (g.size.width - w * k) / 2 + (CGFloat(p[0]) - x0) * k, y: (g.size.height - h * k) / 2 + (CGFloat(p[2]) - z0) * k) }
                ForEach(places) { r in
                    let shape = Path { s in for f in r.floors where f.pts.count > 2 { s.addLines(f.pts.map(at)); s.closeSubpath() } }
                    shape.fill(Color.accentColor.opacity(0.22)).overlay(shape.stroke(Color.accentColor, lineWidth: 1.5)).contentShape(shape).onTapGesture { pick(r.id) }
                }
                ForEach(places) { r in
                    let b = Path { s in for f in r.floors { s.addLines(f.pts.map(at)) } }.boundingRect
                    Text(r.name).font(.caption2.weight(.semibold)).multilineTextAlignment(.center).minimumScaleFactor(0.6).frame(width: max(24, b.width - 4)).position(x: b.midX, y: b.midY).allowsHitTesting(false)
                }
            }
        }
    }
}

/// What to do while the phone looks for its place.
struct Looking: View {
    @ObservedObject var t: Tracker
    let choose: () -> Void
    private var room: String? { t.looking.flatMap { id in t.places.first { $0.id == id }?.name } }
    var body: some View {
        Text(t.hint.isEmpty || t.hint.hasPrefix("Point at a spot") ? "Finding your place" : t.hint).font(.headline).multilineTextAlignment(.center)
        Text(room.map { "Checking \($0). Stand a few steps back and point slowly at furniture, corners and pictures." } ?? "Stand a few steps back and point slowly at furniture, corners and pictures in a room you scanned.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        if t.lookingFor > 20 {
            Text(t.places.isEmpty ? "Still looking. Turn the lights on, then try the room where the scan ended: this scan was made before the app saved every room, so it may only know the last ones." : "Still looking. Turn the lights on as they were during the scan, or try from another side of the room.").font(.callout).multilineTextAlignment(.center)
        }
        if !t.places.isEmpty { Button("Choose the room again", action: choose).buttonStyle(.bordered) }
    }
}
