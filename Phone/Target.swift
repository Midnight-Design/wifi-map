import simd
import SurveyKit
import SwiftUI

/// Where the user is during a scan. On its own, so that following them redraws the target and nothing else.
@MainActor final class Aiming: ObservableObject {
    /// Nil when the phone has lost its place. Kept when the scan ends, so the target fades out as it was.
    @Published private(set) var aim: Aim? = Aim(right: 0, ahead: 0)
    private var points: [SIMD3<Float>] = []

    /// `points` are the positions since the scan began, if any have been seen.
    func begin(_ points: [SIMD3<Float>]) { self.points = points; set(Aim(right: 0, ahead: 0)) }
    func lost() { set(nil) }
    func follow(_ p: SIMD3<Float>, camera: simd_float4x4, top: SIMD3<Float>) {
        points.append(p)
        set(Aim(from: Stand(points).spot, camera: camera, top: top).steady)
    }
    private func set(_ a: Aim?) { if aim != a { aim = a } }
}

/// The spot being scanned, seen from above, over the middle of the camera picture: the cross is where the scan
/// began and the dot is the user, with the way they face pointing up. The scan keeps working inside the circle.
struct Target: View {
    @ObservedObject var t: Tracker
    @ObservedObject var aiming: Aiming
    @Environment(\.verticalSizeClass) private var height
    init(t: Tracker) { self.t = t; aiming = t.aiming }
    private static let size: CGFloat = 150, ring: CGFloat = 96, dot: CGFloat = 14

    private var shown: Bool {
        // Once it is saving, moving no longer matters.
        guard let h = t.state.holdStill, !h.hasPrefix("Saving") else { return false }
        return t.mode == .walk || (t.together && t.phase == .between)
    }
    /// Metres to points. Far away, the dot waits a little outside the circle.
    private func place(_ a: Aim) -> CGSize {
        let k = Self.ring / 2 / CGFloat(PoseTrack.reach), far = max(1, CGFloat(a.distance) * k / ((Self.size - Self.dot) / 2 - 2))
        return CGSize(width: CGFloat(a.right) * k / far, height: -CGFloat(a.ahead) * k / far)
    }

    var body: some View {
        // The panel covers the middle of a sideways phone, so there it sits above the panel.
        ZStack(alignment: height == .compact ? .top : .center) { Color.clear; if shown { marks.transition(.opacity) } }
            .ignoresSafeArea(edges: height == .compact ? [] : .all)
            .animation(.easeOut(duration: 0.3), value: shown).allowsHitTesting(false)
    }
    private var marks: some View {
        ZStack {
            Circle().stroke(lineWidth: 2).frame(width: Self.ring, height: Self.ring)
            Rectangle().frame(width: 26, height: 1.5)
            Rectangle().frame(width: 1.5, height: 26)
            if let a = aiming.aim {
                Circle().overlay { Circle().stroke(.black.opacity(0.6), lineWidth: 1) }.frame(width: Self.dot, height: Self.dot)
                    .offset(place(a)).animation(.linear(duration: 0.1), value: a)
            }
        }
        // The shadow keeps the white lines visible against a white wall.
        .foregroundStyle(.white).frame(width: Self.size, height: Self.size).shadow(color: .black.opacity(0.7), radius: 1.5)
        .accessibilityElement(children: .ignore).accessibilityLabel("Scan target. " + (aiming.aim.map { $0.distance > PoseTrack.reach ? "Step back" : "On target" } ?? "Lost track of you"))
    }
}
