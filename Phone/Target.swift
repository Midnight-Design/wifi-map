import simd
import SurveyKit
import SwiftUI

/// Where the user is during a scan. On its own, so that following them redraws the target and nothing else.
@MainActor final class Aiming: ObservableObject {
    /// Nil when the phone has lost its place. Kept when the scan ends, so the target fades out as it was.
    @Published private(set) var aim: Aim? = Aim(right: 0, ahead: 0)
    /// Outside the limit for so long that the scan may be thrown away.
    @Published private(set) var tooLong = false
    private var points: [SIMD3<Float>] = []

    /// `points` are the positions since the scan began, if any have been seen.
    func begin(_ points: [SIMD3<Float>]) { self.points = points; set(Aim(right: 0, ahead: 0), false) }
    func lost() { set(nil, tooLong) }
    /// `left` is how many seconds the scan still needs. Positions come about ten times a second.
    func follow(_ p: SIMD3<Float>, camera: simd_float4x4, top: SIMD3<Float>, left: Int) {
        points.append(p)
        let s = Stand(points)
        set(Aim(from: s.spot, camera: camera, top: top).steady, s.outside * 10 > points.count + left * 10)
    }
    private func set(_ a: Aim?, _ long: Bool) { if aim != a { aim = a }; if tooLong != long { tooLong = long } }
}

/// The spot being scanned, seen from above: the cross is where the scan began and the dot is the user,
/// with the way they face pointing up. Inside the ring the scan keeps working. Outside it does not.
struct Target: View {
    @ObservedObject var t: Tracker
    @ObservedObject var aiming: Aiming
    init(t: Tracker) { self.t = t; aiming = t.aiming }
    private static let size: CGFloat = 112, ring: CGFloat = 0.62
    private static let good = Color(red: 0.35, green: 0.85, blue: 0.5), edge = Color.yellow, out = Color(red: 1, green: 0.35, blue: 0.32)

    private var shown: Bool {
        // Once it is saving, moving no longer matters.
        guard let h = t.state.holdStill, !h.hasPrefix("Saving") else { return false }
        return t.mode == .walk || (t.together && t.phase == .between)
    }
    private var look: (words: String, color: Color) {
        if aiming.tooLong { return ("Out too long", Self.out) }
        switch aiming.aim?.zone {
        case .good: return ("On target", Self.good)
        case .edge: return ("Near the edge", Self.edge)
        case .out: return ("Step back", Self.out)
        case nil: return ("Lost track of you", .gray)
        }
    }
    private var color: Color { look.color }
    private var limit: String { Locale.current.measurementSystem == .us ? "\(Int((PoseTrack.reach * 39.37).rounded())) in" : "\(Int((PoseTrack.reach * 100).rounded())) cm" }
    /// Metres to points. Far away, the dot waits at the rim.
    private func place(_ a: Aim) -> CGSize {
        let k = Self.size / 2 * Self.ring / CGFloat(PoseTrack.reach), far = max(1, CGFloat(a.distance) * k / (Self.size / 2 - 6))
        return CGSize(width: CGFloat(a.right) * k / far, height: -CGFloat(a.ahead) * k / far)
    }

    var body: some View {
        ZStack { if shown { card.transition(.opacity) } }.animation(.easeOut(duration: 0.3), value: shown).allowsHitTesting(false)
    }
    private var card: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(Self.out.opacity(0.22))
                Circle().fill(Color(white: 0.07)).scaleEffect(Self.ring)
                Circle().fill(Self.good.opacity(0.2)).scaleEffect(Self.ring)
                Circle().stroke(color, lineWidth: 2).frame(width: Self.size * Self.ring, height: Self.size * Self.ring)
                Path { p in
                    let c = Self.size / 2, r = c * Self.ring
                    for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] { p.move(to: CGPoint(x: c + x * 5, y: c + y * 5)); p.addLine(to: CGPoint(x: c + x * r * 0.45, y: c + y * r * 0.45)) }
                }.stroke(.white.opacity(0.7), lineWidth: 1.5)
                Text(limit).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).offset(y: Self.size / 2 * (1 + Self.ring) / 2)
                if let a = aiming.aim {
                    Circle().fill(color).overlay { Circle().stroke(.white, lineWidth: 1.5) }.frame(width: 12, height: 12)
                        .offset(place(a)).animation(.linear(duration: 0.1), value: a)
                }
            }.frame(width: Self.size, height: Self.size)
            Text(look.words).font(.footnote.weight(.semibold)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(width: 150, height: 150).background(Color(white: 0.07))
        .accessibilityElement(children: .ignore).accessibilityLabel("Scan target. \(look.words)")
    }
}
