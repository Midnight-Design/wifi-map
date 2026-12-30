import SwiftUI
import WebKit

/// One map page kept ready while the app is on its home screen, so opening the map only has to show it.
@MainActor final class WarmMap: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var look = "dark"
    private let walk: Walk
    private var view: WKWebView?, files: MapFiles?
    /// The saved files the page shows, and those it has read but not drawn yet.
    private var stamp: String?, reading: String?
    /// The walk to show next, and the one being loaded.
    private var wanted: UUID?, asked: UUID?
    private var shown = false, busy = false, again = false, turn = 0
    init(walk: Walk) {
        self.walk = walk; super.init()
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if self?.shown == false { self?.drop() } } }
    }
    /// Builds the page, or reads the files again if they changed.
    func warm(opening: Bool = false) {
        guard let v = view else { return build() }
        let current = !busy && stamp != nil && stamp == walk.stamp()
        // Never open on a map that is known to be old, or that is about to change.
        if opening, !current { v.isHidden = true }
        if busy { again = true; return }
        if !current { return run(v, "await window.reloadMap(id)") }
        if let id = wanted { wanted = nil; v.evaluateJavaScript("window.openWalk('\(id.uuidString)'); 0") }
    }
    func show(_ id: UUID?) -> WKWebView { shown = true; wanted = id ?? wanted; warm(opening: true); return view! }
    func hide() { shown = false }
    /// Scanning needs the memory, and would redraw a map nobody sees.
    func drop() {
        view = nil; files = nil; walk.onSaved = nil; walk.onPosition = nil
        stamp = nil; reading = nil; wanted = nil; asked = nil; busy = false; again = false; turn += 1
    }
    private func build() {
        let f = MapFiles(index: { [weak self, walk] in self?.reading = walk.stamp(); return walk.index() }, onLook: { [weak self] in self?.look = $0 }, onNames: { [walk] in walk.rename($0) })
        let v = MapPage.view(walk, f, open: wanted); wanted = nil; busy = true; v.frame = UIScreen.main.bounds; v.navigationDelegate = self
        v.isOpaque = false; v.backgroundColor = .clear; v.scrollView.isScrollEnabled = false; v.scrollView.contentInsetAdjustmentBehavior = .never
        walk.onSaved = { [weak self] id in self?.wanted = id ?? self?.wanted; self?.warm() }
        view = v; files = f
    }
    /// Runs one load and waits until its map is drawn. The first one is the page loading by itself, so a
    /// walk asked for meanwhile is opened after it.
    private func run(_ v: WKWebView, _ script: String, first: Bool = false) {
        busy = true; turn += 1; let mine = turn; if !first { asked = wanted; wanted = nil }
        v.callAsyncJavaScript(script, arguments: ["id": asked?.uuidString ?? NSNull()], in: nil, in: .page) { [weak self] r in
            guard let self, mine == turn else { return }
            busy = false
            if first, case .failure = r { return drop() }   // built anew at the next opening
            if case .success = r { stamp = reading; asked = nil } else { stamp = nil; again = false; wanted = wanted ?? asked }   // the next opening tries again
            if stamp != nil || again, again || wanted != nil { again = false; warm(opening: v.isHidden) }
            if !busy { v.isHidden = false }
        }
    }
    func webView(_ v: WKWebView, didFinish n: WKNavigation!) {
        guard v === view else { return }
        run(v, "await window.mapReady", first: true)
    }
    func webView(_ v: WKWebView, didFail n: WKNavigation!, withError e: Error) { if v === view { drop() } }
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { if v === view { drop() } }
    /// iOS may end the page's process at any time. The page's address keeps the walk it was showing.
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) {
        guard v === view else { return }
        guard shown else { return drop() }
        turn += 1; stamp = nil; wanted = wanted ?? asked; busy = true; v.isHidden = false; v.reload()
    }
}

struct MapScreen: View {
    @ObservedObject var map: WarmMap
    var id: UUID?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); Button("Done") { dismiss() }.font(.headline).padding(.horizontal, 16).padding(.vertical, 8) }
            Page(map: map, id: id).ignoresSafeArea(edges: .bottom)
        }
        .background((map.look == "paper" ? Color(red: 0.961, green: 0.957, blue: 0.941) : Color(red: 0.063, green: 0.078, blue: 0.098)).ignoresSafeArea())
        .preferredColorScheme(map.look == "paper" ? .light : .dark)
        .onDisappear { map.hide() }
    }
    struct Page: UIViewRepresentable {
        let map: WarmMap, id: UUID?
        func makeUIView(context: Context) -> WKWebView { map.show(id) }
        func updateUIView(_ v: WKWebView, context: Context) {}
    }
}
