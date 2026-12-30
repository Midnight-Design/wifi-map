import Foundation
import simd

/// Checks that catch a scan whose coordinates restarted partway through.
public enum Placement {
    /// How much of a new room's floor lies on rooms already scanned, from 0 to 1.
    /// Neighbouring rooms barely touch, so a high value means it landed on top of one.
    public static func overlap(_ room: [FloorShape], on others: [FloorShape]) -> Double {
        var total = 0, hit = 0
        for f in room where f.pts.count > 2 {
            let xs = f.pts.map { $0[0] }, zs = f.pts.map { $0[2] }, y = f.pts[0][1]
            let level = others.filter { $0.pts.count > 2 && abs($0.pts[0][1] - y) < 1 }
            for x in stride(from: xs.min()! + 0.1, through: xs.max()!, by: 0.2) {
                for z in stride(from: zs.min()! + 0.1, through: zs.max()!, by: 0.2) where inside(f, x, z) {
                    total += 1
                    if level.contains(where: { inside($0, x, z) }) { hit += 1 }
                }
            }
        }
        return total == 0 ? 0 : Double(hit) / Double(total)
    }

    /// Whether something held at `p` is in the room with this floor, and on its storey.
    public static func isIn(_ floors: [FloorShape], _ p: SIMD3<Float>) -> Bool {
        floors.contains { f in
            guard let y = f.pts.first?[1], f.pts.count > 2 else { return false }
            return p.y > y - 0.2 && p.y < y + 2.3 && inside(f, p.x, p.z)
        }
    }

    static func inside(_ f: FloorShape, _ x: Float, _ z: Float) -> Bool {
        var c = false, j = f.pts.count - 1
        for i in f.pts.indices {
            let a = f.pts[i], b = f.pts[j]
            if (a[2] > z) != (b[2] > z), x < (b[0] - a[0]) * (z - a[2]) / (b[2] - a[2]) + a[0] { c.toggle() }
            j = i
        }
        return c
    }

    /// Whether a camera could not have moved this far, or turned this much, in this time.
    public static func jumped(_ a: simd_float4x4, _ b: simd_float4x4, seconds: Double) -> Bool {
        let far = simd_distance(a.position, b.position) > Float(0.5 + 4 * seconds)
        let turn = acos(min(1, max(-1, simd_dot(simd_normalize(SIMD3(a.columns.2.x, a.columns.2.y, a.columns.2.z)), simd_normalize(SIMD3(b.columns.2.x, b.columns.2.y, b.columns.2.z))))))
        return far || Double(turn) > 0.6 + 7 * seconds
    }
}
