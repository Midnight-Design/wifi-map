import WebKit

/// Serves the viewer from the app bundle and the saved data beside it.
final class MapFiles: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
    let index: @MainActor () -> Data, onLook: (String) -> Void, onNames: @MainActor (String) -> Void
    init(index: @escaping @MainActor () -> Data, onLook: @escaping (String) -> Void, onNames: @escaping @MainActor (String) -> Void) { self.index = index; self.onLook = onLook; self.onNames = onNames }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let s = m.body as? String else { return }
        if m.name == "look" { onLook(s) } else { onNames(s) }
    }
    func webView(_ w: WKWebView, start t: WKURLSchemeTask) {
        let url = t.request.url!, path = url.path
        let root = Bundle.main.resourceURL!.appending(path: "Viewer").standardizedFileURL
        let file = root.appending(path: path).standardizedFileURL
        let body = path == "/data/index.json" ? MainActor.assumeIsolated(index) : file.path.hasPrefix(root.path + "/") ? try? Data(contentsOf: file) : nil
        let type = ["html": "text/html", "js": "text/javascript", "css": "text/css", "json": "application/json"][url.pathExtension] ?? "application/octet-stream"
        t.didReceive(HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: ["Content-Type": type, "Cache-Control": "no-store"])!)
        t.didReceive(body ?? Data()); t.didFinish()
    }
    func webView(_ w: WKWebView, stop t: WKURLSchemeTask) {}
}

@MainActor enum MapPage {
    static func view(_ walk: Walk, _ files: MapFiles, open: UUID? = nil) -> WKWebView {
        let c = WKWebViewConfiguration(); c.setURLSchemeHandler(files, forURLScheme: "wifimap")
        for n in ["look", "names"] { c.userContentController.add(files, name: n) }
        let v = WKWebView(frame: .zero, configuration: c)
        v.load(URLRequest(url: URL(string: "wifimap://app/index.html\(open.map { "?walk=\($0.uuidString)" } ?? "")")!))
        walk.onSaved = { [weak v] id in v?.evaluateJavaScript("window.reloadMap?.(\(id.map { "'\($0.uuidString)'" } ?? "undefined")); 0") }
        walk.onPosition = { [weak v] p in v?.evaluateJavaScript("window.here?.(\(p.map { "[\($0[0]),\($0[1]),\($0[2])]" } ?? "null")); 0") }
        return v
    }
}
