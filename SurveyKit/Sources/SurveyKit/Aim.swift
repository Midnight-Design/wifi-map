import simd

/// Where the user is from the spot being scanned, seen from above with the way they face pointing up.
public struct Aim: Equatable, Sendable {
    public var right: Float, ahead: Float
    public init(right: Float, ahead: Float) { self.right = right; self.ahead = ahead }
    /// `camera` is where the phone is and how it is turned, in the same coordinates as `spot`. `top` points to the upper edge of the screen.
    public init(from spot: SIMD3<Float>, camera: simd_float4x4, top: SIMD3<Float>) {
        let look = -camera.columns.2
        var f = SIMD2(look.x, look.z)
        // Pointed at the floor or the ceiling, the lens has no direction, but the top edge of the screen does.
        if simd_length(f) < 0.5 { f = SIMD2(top.x, top.z) * (look.y > 0 ? -1 : 1) }
        f = simd_length(f) > 0.001 ? simd_normalize(f) : SIMD2(0, -1)
        let d = SIMD2(camera.columns.3.x - spot.x, camera.columns.3.z - spot.z)
        self.init(right: simd_dot(d, SIMD2(-f.y, f.x)), ahead: simd_dot(d, f))
    }
    public var distance: Float { (right * right + ahead * ahead).squareRoot() }
    public static func floor(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_length(SIMD2(a.x - b.x, a.z - b.z)) }

    /// The same place to the nearest 2 cm, so a hand that shakes a little does not redraw the screen.
    public var steady: Aim { Aim(right: (right * 50).rounded() / 50, ahead: (ahead * 50).rounded() / 50) }

    public enum Zone: Sendable { case good, edge, out }
    public var zone: Zone { distance > PoseTrack.reach ? .out : distance > PoseTrack.reach * 0.75 ? .edge : .good }
}

/// Where someone stands during a scan. The recorder judges the scan by this and the phone draws it, so the two agree.
public struct Stand: Sendable {
    /// The middle of all positions, and the one that counts as the target.
    public let middle: SIMD3<Float>, spot: SIMD3<Float>
    /// How many positions were out of reach.
    public let outside: Int
    /// `points` are in order and not empty.
    public init(_ points: [SIMD3<Float>], reach: Float = PoseTrack.reach) {
        func mid(_ i: Int) -> Float { let v = points.map { $0[i] }.sorted(); return v[v.count / 2] }
        let m = SIMD3(mid(0), mid(1), mid(2)), first = points[0]
        let a = points.filter { Aim.floor($0, first) > reach }.count, b = points.filter { Aim.floor($0, m) > reach }.count
        // The target is where the scan began, unless the user took a step just then and stood still after it.
        middle = m; outside = min(a, b); spot = a * 10 > points.count && b < a ? m : first
    }
}
