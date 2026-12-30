import SurveyKit
import SwiftUI

/// A thin line along the top edge of the controls that fills while a spot is scanned.
struct ScanBar: View {
    let s: WalkState
    var shown = true
    @State private var fill = ScanFill()
    @State private var saves = 0
    private struct Cue: Equatable { var step: ScanStep?, hold: String?, walking: Bool, stops: Int, scanned: ScanResult?, shown: Bool }

    var body: some View {
        ZStack(alignment: .leading) {
            if fill.phase != .idle {
                let fill = fill   // the last value, which stays on screen while the bar fades out
                // Drawn from the clock rather than by an animation, so the bar can never run ahead of the scan.
                // Half the frame rate is plenty for something this slow, and leaves the camera alone.
                TimelineView(.animation(minimumInterval: 1 / 30, paused: fill.phase == .failed)) { _ in
                    let full = fill.fill(ProcessInfo.processInfo.systemUptime)
                    Rectangle().fill(fill.phase == .failed ? Color.gray : Color.accentColor).scaleEffect(x: full, anchor: .leading)
                        .background { Rectangle().fill(Color.primary.opacity(0.1)) }
                        .accessibilityElement()
                        .accessibilityLabel(fill.phase == .saved ? "Spot saved" : fill.phase == .failed ? "Scan not saved" : "Scanning this spot")
                        .accessibilityValue(fill.phase == .filling ? "\(Int(full * 20) * 5) percent" : "")
                        .accessibilityAddTraits(.updatesFrequently)
                }.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 3).allowsHitTesting(false)
        .onChange(of: Cue(step: s.step, hold: s.holdStill, walking: s.walking, stops: s.stops, scanned: s.scanned, shown: shown), initial: true) { follow() }
        .task(id: over) {
            guard let mine = over else { return }
            try? await Task.sleep(for: .seconds(fill.phase == .saved ? ScanFill.closing + 0.3 : 1.2)); guard !Task.isCancelled, over == mine else { return }
            withAnimation(.easeOut(duration: 0.4)) { fill.clear() }
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: saves)
        #endif
    }

    /// When the scan ended, for as long as its bar is still shown. The next scan cancels what is left of it.
    private var over: Double? { fill.phase == .saved || fill.phase == .failed ? fill.ended : nil }
    private func follow() {
        guard shown else { fill = ScanFill(); return }
        let was = fill.phase
        fill.follow(s, now: ProcessInfo.processInfo.systemUptime)
        guard fill.phase != was else { return }
        switch fill.phase {
        case .filling: say("Scan started. Hold still.")
        case .saved: saves += 1; say("Spot saved")
        case .failed: if s.trouble == nil { say("Scan not saved") }   // the warning speaks for itself
        case .idle: break
        }
    }
    private func say(_ t: String) { AccessibilityNotification.Announcement(t).post() }
}
