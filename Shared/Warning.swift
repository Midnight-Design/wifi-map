import SurveyKit
import SwiftUI

/// A slim red line for something that has to be redone or is not being saved. Anything smaller stays plain text.
/// Draw it over the other views, never among them, so nothing jumps when it comes or goes.
struct WarningPill: View {
    let text: String
    var detail: String?
    /// Names this one occurrence, so it is felt and spoken once even if the view is drawn again.
    var id: UUID?
    private static var last: UUID?

    var body: some View {
        VStack(spacing: 2) {
            Label(text, systemImage: "exclamationmark.triangle.fill").font(.headline).lineLimit(2).minimumScaleFactor(0.8)
            if let detail { Text(detail).font(.footnote).fixedSize(horizontal: false, vertical: true) }
        }.multilineTextAlignment(.center).accessibilityElement(children: .combine)
        .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity)
        .background(Color(red: 0.78, green: 0.07, blue: 0.1), in: RoundedRectangle(cornerRadius: 22, style: .continuous)).transition(.opacity)
        .onAppear(perform: notice).onChange(of: id) { notice() }
    }
    private func notice() {
        if let id { guard id != Self.last else { return }; Self.last = id }
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
        AccessibilityNotification.Announcement([text, detail].compactMap { $0 }.joined(separator: " ")).post()
    }
}

/// Missed scans and failed saves, the same on both devices. One at a time: the other shows once this has faded.
struct TroublePills: View {
    let s: WalkState
    var body: some View {
        if let t = s.trouble { WarningPill(text: t.title, detail: t.help, id: t.id) }
        else if s.unsaved == true { WarningPill(text: "Not saved. Free up space.") }
    }
}
