import SurveyKit
import SwiftUI

/// Runs a `ScanRing` from the recorder's state: when to draw it, and what is felt, heard and spoken.
struct RingHost<Content: View>: View {
    let s: WalkState
    var shown = true
    /// How long the closed ring stays, which includes whatever `content` does with it.
    var stays = 1.5
    @ViewBuilder let content: (ScanRing, Double) -> Content
    @State private var ring = ScanRing()
    @State private var starts = 0
    @State private var closed = 0
    private struct Cue: Equatable { var step: ScanStep?, hold: String?, walking: Bool, stops: Int, scanned: ScanResult?, shown: Bool }

    var body: some View {
        ZStack {
            if ring.phase != .idle {
                // Drawn from the clock rather than by an animation, so the ring can never run ahead of the scan.
                // Half the frame rate is plenty for the slow part, and leaves the camera alone.
                TimelineView(.animation(minimumInterval: ring.phase == .filling ? 1 / 30 : nil, paused: ring.phase == .failed)) { _ in content(ring, ProcessInfo.processInfo.systemUptime) }
                    .transition(.opacity)
            }
        }
        .onChange(of: Cue(step: s.step, hold: s.holdStill, walking: s.walking, stops: s.stops, scanned: s.scanned, shown: shown), initial: true) { follow() }
        .task(id: over) {
            guard over != nil else { return }
            if ring.phase == .saved {
                try? await Task.sleep(for: .seconds(ScanRing.closing)); guard !Task.isCancelled else { return }
                closed += 1; say("Spot saved")
                #if os(macOS)
                let pop = NSSound(named: "Pop"); pop?.volume = 0.4; pop?.play()
                #endif
            } else { say("Scan not saved") }
            try? await Task.sleep(for: .seconds(stays - ScanRing.closing)); guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { ring.clear() }
        }
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: starts)
        .sensoryFeedback(.success, trigger: closed)
        #endif
    }

    /// When the scan ended, for as long as its ring is still shown. The next scan cancels what is left of it.
    private var over: Double? { ring.phase == .saved || ring.phase == .failed ? ring.ended : nil }
    private func follow() {
        guard shown else { ring = ScanRing(); return }
        let was = ring.phase
        ring.follow(s, now: ProcessInfo.processInfo.systemUptime)
        if ring.phase == .filling, was != .filling { starts += 1; say("Scan started. Hold still.") }
    }
    private func say(_ t: String) { AccessibilityNotification.Announcement(t).post() }
}

/// A ring that closes around a dot, the spot being scanned.
struct RingFace: View {
    let ring: ScanRing, now: Double
    var size = 180.0
    var onCamera = false
    @Environment(\.accessibilityReduceMotion) private var still
    static let blue = Color(red: 0.2, green: 0.55, blue: 0.93), sky = Color(red: 0.45, green: 0.8, blue: 1), mint = Color(red: 0.3, green: 0.88, blue: 0.62)

    var body: some View {
        let fill = ring.fill(now), line = size * 0.06, across = size - line
        let saved = ring.phase == .saved, failed = ring.phase == .failed
        // Seconds since the ring closed.
        let age = saved ? now - ring.ended - ScanRing.closing : -1
        let shut = age >= 0
        let kick = !shut || still ? 0 : exp(-age * 7) * sin(age * 16)
        let breath = still || ring.phase != .filling ? 0 : (sin(now * 2.6) + 1) / 2
        let track = onCamera ? Color.white : Color.primary
        ZStack {
            if onCamera { Circle().fill(.black.opacity(0.38)) }
            if shut, !still {
                let x = min(1, age / 0.6)
                Circle().stroke(Self.mint, lineWidth: line * 0.5 * (1 - x)).frame(width: across, height: across).scaleEffect(1 + 0.3 * (1 - pow(1 - x, 3))).opacity(1 - x)
            }
            Circle().stroke(track.opacity(0.16), lineWidth: line).frame(width: across, height: across)
            // The space around the spot closes in along with the ring.
            if !shut, !failed, !still {
                Circle().fill(Self.blue.opacity(0.16 + 0.08 * breath)).overlay { Circle().stroke(Self.sky.opacity(0.5), lineWidth: 1) }
                    .frame(width: size * (0.8 - 0.58 * fill), height: size * (0.8 - 0.58 * fill))
            }
            if shut { Circle().stroke(Self.mint, lineWidth: line).frame(width: across, height: across) } else {
                Circle().trim(from: 0, to: fill)
                    .stroke(failed ? AnyShapeStyle(Color.gray) : AnyShapeStyle(AngularGradient(colors: [Self.blue, Self.sky], center: .center, startAngle: .zero, endAngle: .degrees(360 * max(fill, 0.05)))),
                            style: StrokeStyle(lineWidth: line, lineCap: .round, dash: failed ? [line * 0.1, line * 1.6] : []))
                    .rotationEffect(.degrees(-90)).frame(width: across, height: across)
                if !failed, fill > 0.004 {
                    Circle().fill(.white).frame(width: line * (0.5 + 0.2 * breath)).offset(y: -across / 2).rotationEffect(.degrees(360 * fill))
                }
            }
            if !failed { Circle().fill(shut ? Self.mint : onCamera ? .white : Self.blue).frame(width: size * (shut ? 0.42 : 0.1)).scaleEffect(1 + 0.35 * kick) }
            if shut { Image(systemName: "checkmark").font(.system(size: size * 0.2, weight: .bold)).foregroundStyle(.black.opacity(0.75)).scaleEffect(1 + 0.35 * kick) }
            if failed { Image(systemName: "xmark").font(.system(size: size * 0.2, weight: .bold)).foregroundStyle(track.opacity(0.9)) }
        }
        .frame(width: size, height: size)
        .scaleEffect(1 + 0.12 * kick)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(saved ? "Spot saved" : failed ? "Scan not saved" : "Scanning this spot")
        .accessibilityValue(ring.phase == .filling ? "\(Int(fill * 20) * 5) percent" : "")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

#if os(macOS)
struct RingRow: View {
    let s: WalkState
    var body: some View {
        // Gone before the controls below slide up into its place.
        RingHost(s: s) { ring, now in RingFace(ring: ring, now: now, size: 132).padding(.vertical, 14).opacity(ring.phase == .filling ? 1 : min(1, max(0, (ring.ended + 1.45 - now) / 0.2))) }.frame(maxWidth: .infinity)
    }
}
#endif
