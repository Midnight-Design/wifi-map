import SwiftUI

/// The one thing that matters most right now: something to redo, or something not being saved.
struct Warnings: View {
    @ObservedObject var t: Tracker
    /// The scan screen already shows its own pill for these.
    private var shown: Bool {
        guard t.mode == .scan else { return false }
        if case .failed = t.phase { return true }
        return t.saveProblem != nil && t.busy == nil
    }
    var body: some View {
        if shown { EmptyView() }
        else if let c = t.cut, !t.solo || t.mode == .home { WarningPill(text: "Mac disconnected. Plug it back in.", id: c) }
        // A walk's old trouble means nothing while only the house is scanned.
        else if t.state.trouble != nil, t.mode != .scan || t.together { TroublePills(s: t.state) }
        else if t.mode == .scan, t.phase == .finding, t.jumped { WarningPill(text: "The phone lost its place.") }
        else if t.mode != .scan || t.together { TroublePills(s: t.state) }
    }
}

extension View {
    /// Floats the warnings just above this panel. A sideways phone has no room there, so they cover its top edge instead.
    func warnings(_ t: Tracker) -> some View { modifier(Floating(t: t)) }
}
private struct Floating: ViewModifier {
    @ObservedObject var t: Tracker
    @Environment(\.verticalSizeClass) private var height
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            // The clear layer keeps its size while the pill fades, or the pill would slide as it goes.
            ZStack(alignment: height == .compact ? .top : .bottom) { Color.clear; Warnings(t: t) }.animation(.easeOut(duration: 0.5), value: t.state.trouble).allowsHitTesting(false)
                .alignmentGuide(.top) { height == .compact ? $0[.top] : $0[.bottom] + 8 }
        }
    }
}
