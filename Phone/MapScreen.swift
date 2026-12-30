import SwiftUI
import WebKit

struct MapScreen: View {
    let walk: Walk
    var id: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var look = "dark"
    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); Button("Done") { dismiss() }.font(.headline).padding(.horizontal, 16).padding(.vertical, 8) }
            Page(walk: walk, id: id) { look = $0 }.ignoresSafeArea(edges: .bottom)
        }
        .background((look == "paper" ? Color(red: 0.961, green: 0.957, blue: 0.941) : Color(red: 0.063, green: 0.078, blue: 0.098)).ignoresSafeArea())
        .preferredColorScheme(look == "paper" ? .light : .dark)
    }
    struct Page: UIViewRepresentable {
        let walk: Walk, id: UUID?, onLook: (String) -> Void
        func makeCoordinator() -> MapFiles { MapFiles(index: { [walk] in walk.index() }, onLook: onLook, onNames: { [walk] in walk.rename($0) }) }
        func makeUIView(context: Context) -> WKWebView {
            let v = MapPage.view(walk, context.coordinator, open: id)
            v.isOpaque = false; v.backgroundColor = .clear; v.scrollView.isScrollEnabled = false; v.scrollView.contentInsetAdjustmentBehavior = .never
            return v
        }
        func updateUIView(_ v: WKWebView, context: Context) {}
    }
}
