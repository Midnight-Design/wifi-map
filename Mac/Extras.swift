import AppKit

extension Walk {
    func openLocationSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!) }
    func showFiles() { NSWorkspace.shared.activateFileViewerSelecting([library.root]) }

    func printMarkers() {
        let url = FileManager.default.temporaryDirectory.appending(path: "WiFi Map markers.pdf")
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let c = CGContext(url as CFURL, mediaBox: &page, nil) else { return }
        let side = MarkerArt.width / 0.0254 * 72
        for i in 0..<MarkerArt.count {
            c.beginPDFPage(nil)
            c.draw(MarkerArt.image(i), in: CGRect(x: (612 - side) / 2, y: 230, width: side, height: side))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            let text = "Marker \(i + 1). Print at 100% (the square must measure 16 cm). Tape it flat on a wall at chest height."
            text.draw(in: CGRect(x: 80, y: 150, width: 452, height: 50), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
            NSGraphicsContext.current = nil
            c.endPDFPage()
        }
        c.closePDF(); NSWorkspace.shared.open(url)
    }
}
