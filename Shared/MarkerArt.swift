import CoreGraphics
import Foundation

/// Printed markers let the phone correct its position. Both apps draw them from
/// the same seed, so the paper and the phone's reference picture always match.
enum MarkerArt {
    static let count = 8
    /// Printed width in metres. ARKit needs this to judge distance.
    static let width: CGFloat = 0.16
    static func name(_ i: Int) -> String { "marker-\(i + 1)" }

    /// Irregular overlapping blocks: ARKit needs corners at several sizes and no repetition.
    static func image(_ index: Int, pixels: Int = 1024) -> CGImage {
        let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        var s = UInt64(index + 1) &* 0x9E3779B97F4A7C15
        func rnd() -> CGFloat {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            return CGFloat(s % 10_000) / 10_000
        }
        let n = CGFloat(pixels)
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: n, height: n))
        for k in 0..<240 {
            let big = k < 40
            let w = n * (big ? 0.08 + 0.2 * rnd() : 0.015 + 0.06 * rnd()), h = n * (big ? 0.08 + 0.2 * rnd() : 0.015 + 0.06 * rnd())
            c.saveGState()
            c.translateBy(x: rnd() * n, y: rnd() * n); c.rotate(by: rnd() * .pi)
            c.setFillColor(gray: [0, 0.35, 0.7, 1][Int(rnd() * 3.99)], alpha: 1)
            c.fill(CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            c.restoreGState()
        }
        return c.makeImage()!
    }
}
