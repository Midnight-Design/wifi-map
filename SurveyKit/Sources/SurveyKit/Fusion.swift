import Foundation
import simd

/// Estimates phone clock minus Mac clock. The exchange with the shortest round
/// trip has the least room for error, so it wins.
public struct ClockSync {
    private var recent: [(rtt: Double, offset: Double)] = []
    public init() {}
    public mutating func add(sent: Double, received: Double, phone: Double) {
        guard received >= sent else { return }
        recent.append((received - sent, phone - (sent + received) / 2))
        if recent.count > 30 { recent.removeFirst() }
    }
    public var offset: Double? { recent.min { $0.rtt < $1.rtt }?.offset }
    public mutating func reset() { recent = [] }
}

public struct PoseTrack {
    public private(set) var poses: [Pose] = []
    /// Bridging a longer hole would invent a position.
    public static let maxGap = 0.5
    public init() {}
    public var lastSeq: Int { poses.last?.seq ?? -1 }
    public var latest: Double? { poses.last?.t }

    public mutating func add(_ new: [Pose]) {
        for p in new where p.seq > lastSeq { poses.append(p) }
    }

    public mutating func discard(since t: Double) { poses.removeAll { $0.t >= t } }

    public func position(at t: Double) -> SIMD3<Float>? {
        var lo = 0, hi = poses.count
        while lo < hi { let m = (lo + hi) / 2; if poses[m].t < t { lo = m + 1 } else { hi = m } }
        guard lo < poses.count else { return nil }
        let b = poses[lo]
        if b.t == t { return b.ok ? b.p.vec3 : nil }
        guard lo > 0 else { return nil }
        let a = poses[lo - 1]
        guard a.ok, b.ok, b.t - a.t <= Self.maxGap else { return nil }
        return simd_mix(a.p.vec3, b.p.vec3, SIMD3(repeating: Float((t - a.t) / (b.t - a.t))))
    }

    /// How far the phone may stray during a scan, in metres over the floor. The phone draws this limit too.
    /// Height does not count: lowering the phone is not walking away, and a target seen from above cannot show it.
    public static let reach: Float = 0.8
    public enum Rest: Equatable { case at(SIMD3<Float>), moved, unknown }
    /// Where the phone stood during a scan. Tracking may drop out for part of it, and
    /// positions arrive in batches, so this never depends on one instant.
    public func rest(from a: Double, to b: Double, slack: Double = 5, reach: Float = PoseTrack.reach) -> Rest {
        let near = poses.drop { $0.t < a - slack }.prefix { $0.t <= b + slack }.filter(\.ok)
        var use = near.filter { $0.t >= a && $0.t <= b }
        if use.count < 5 {
            // Hardly seen during the scan: the same place before and after is as good.
            guard let before = near.last(where: { $0.t <= a + 1 }), let after = near.first(where: { $0.t >= b - 1 }) else { return .unknown }
            use = [before, after]
            if Aim.floor(before.p.vec3, after.p.vec3) > reach { return .moved }
            return .at((before.p.vec3 + after.p.vec3) / 2)
        }
        let s = Stand(use.map(\.p.vec3), reach: reach)
        return s.outside * 10 > use.count ? .moved : .at(s.middle)
    }
    /// Whether the phone knew where it was at some point since `t`.
    public func placed(since t: Double) -> Bool { poses.reversed().prefix { $0.t >= t }.contains(where: \.ok) }

    /// The path thinned to one point per `step` metres.
    public func path(step: Float) -> [[Float]] {
        var out: [[Float]] = []
        for p in poses where p.ok {
            if let l = out.last, simd_distance(l.vec3, p.p.vec3) < step { continue }
            out.append(p.p)
        }
        return out
    }
}

/// Holds readings until the phone's track has caught up, then gives them a position.
public struct Joiner {
    public var track = PoseTrack()
    public var clock = ClockSync()
    public private(set) var dropped = 0
    private var waiting: [LiveSample] = [], overheard: [Heard] = []
    /// Added to the phone camera's position. The laptop's antennas sit about this far below the phone's camera.
    /// Sideways offset is ignored: it is smaller than the tracking error.
    public var offset = SIMD3<Float>(0, -0.15, 0)
    public init() {}

    public func position(macTime: Double) -> SIMD3<Float>? {
        guard let o = clock.offset else { return nil }
        return track.position(at: macTime + o).map { $0 + offset }
    }

    public func rest(from a: Double, to b: Double) -> PoseTrack.Rest {
        guard let o = clock.offset else { return .unknown }
        if case let .at(p) = track.rest(from: a + o, to: b + o) { return .at(p + offset) }
        return track.rest(from: a + o, to: b + o)
    }
    public func placed(since t: Double) -> Bool { clock.offset.map { track.placed(since: t + $0) } ?? false }

    public mutating func add(_ s: LiveSample) { waiting.append(s) }
    public mutating func add(_ h: [Heard]) { overheard += h }

    /// Forgets positions and waiting readings since a phone time. Returns the matching Mac time.
    public mutating func discard(since phone: Double) -> Double? {
        guard let o = clock.offset else { return nil }
        track.discard(since: phone); waiting.removeAll { $0.t >= phone - o }; overheard.removeAll { $0.t >= phone - o }
        return phone - o
    }

    public mutating func drain(now: Double) -> [LiveSample] {
        let r = place(waiting, now); waiting = r.waiting; dropped += r.lost; return r.placed
    }
    public mutating func drainHeard(now: Double) -> [Heard] {
        let r = place(overheard, now); overheard = r.waiting; return r.placed
    }
    private func place<T: Placed>(_ all: [T], _ now: Double) -> (placed: [T], waiting: [T], lost: Int) {
        var out: [T] = [], keep: [T] = [], lost = 0
        for var s in all {
            if let p = position(macTime: s.t) { s.p = p.array; out.append(s); continue }
            let caughtUp = clock.offset.map { (track.latest ?? -.infinity) > s.t + $0 } ?? false
            if caughtUp || now - s.t > 5 { lost += 1 } else { keep.append(s) }
        }
        return (out, keep, lost)
    }
}

/// Lines a new or drifted AR session up with the house using a printed marker.
public enum MarkerFix {
    /// Both sessions are gravity-aligned, so they differ by a turn about y and a shift.
    public static func full(known: simd_float4x4, seen: simd_float4x4) -> simd_float4x4 {
        let d = known * seen.inverse
        let yaw = atan2(d.columns.2.x - d.columns.0.z, d.columns.0.x + d.columns.2.z)
        var r = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)))
        r.columns.3 = SIMD4(known.position - r.apply(seen.position), 1)
        return r
    }
    /// Once aligned, only shift. Marker angle noise would swing distant rooms.
    public static func shift(current: simd_float4x4, known: simd_float4x4, seen: simd_float4x4) -> simd_float4x4 {
        var r = current
        r.columns.3 += SIMD4(known.position - current.apply(seen.position), 0)
        return r
    }
}

public func median(_ v: [Double]) -> Double? {
    guard !v.isEmpty else { return nil }
    let s = v.sorted(), m = s.count / 2
    return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
}
