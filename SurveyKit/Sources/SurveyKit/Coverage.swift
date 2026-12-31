import simd

/// Which parts of the house have been walked, and which were missed.
public struct Coverage: Sendable {
    /// A part of a room with no reading near it.
    public struct Gap: Equatable, Sendable {
        public var room: String?, distance: Float
        public var upstairs: Bool, downstairs: Bool
    }
    /// Measured by hiding readings of a real walk: the map is off by about 3 dB at 1 m from a reading and 4 dB at 2 m.
    public static let reach: Float = 1.5
    public static let step: Float = 0.5
    /// Smaller leftovers are closets and corners behind furniture.
    private static let least = 6

    private struct Line: Sendable { var a: SIMD2<Float>, b: SIMD2<Float>, y: Float }
    /// Middles of small squares of floor.
    public let cells: [SIMD3<Float>]
    public private(set) var done: [Bool]
    /// Goes up when more has been covered.
    public private(set) var version = 0
    private let walls: [Line], ways: [Line], rooms: [RoomLabel]
    private var last: SIMD3<Float>?

    public init(_ h: House) {
        func lines(_ kinds: Set<Surface.Kind>) -> [Line] {
            h.surfaces.filter { kinds.contains($0.kind) && $0.m.count == 16 && $0.m.allSatisfy(\.isFinite) && $0.w.isFinite }.map { s in
                let c = SIMD2(s.m[12], s.m[14]), half = SIMD2(s.m[0], s.m[2]) * s.w / 2; return Line(a: c - half, b: c + half, y: s.m[13])
            }
        }
        walls = lines([.wall]); ways = lines([.door, .opening]); rooms = h.rooms
        var all: [SIMD3<Float>] = []
        for f in h.floors where f.pts.count > 2 && f.pts.allSatisfy({ $0.count == 3 && $0.allSatisfy { abs($0) < 1000 } }) {
            // Every floor uses the same lattice, so rooms that share an edge share no square twice.
            let xs = f.pts.map { $0[0] }, zs = f.pts.map { $0[2] }, y = f.pts[0][1], s = Self.step
            guard xs.max()! - xs.min()! < 100, zs.max()! - zs.min()! < 100 else { continue }   // a broken scan, not a room
            for i in Int((xs.min()! / s).rounded(.down))...Int((xs.max()! / s).rounded(.up)) {
                for j in Int((zs.min()! / s).rounded(.down))...Int((zs.max()! / s).rounded(.up)) {
                    let p = SIMD3((Float(i) + 0.5) * s, y, (Float(j) + 0.5) * s)
                    if Placement.inside(f, p.x, p.z), !all.contains(where: { abs($0.y - y) < 1 && $0.x == p.x && $0.z == p.z }) { all.append(p) }
                }
            }
        }
        cells = all; done = Array(repeating: false, count: all.count)
    }

    /// Whether something held at `p` is above this square, on the same storey.
    private static func above(_ cell: SIMD3<Float>, _ p: SIMD3<Float>) -> Bool { p.y > cell.y - 0.2 && p.y < cell.y + 2.3 }
    private static func cross(_ p: SIMD2<Float>, _ q: SIMD2<Float>, _ l: Line) -> Bool {
        func side(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        return side(l.a, l.b, p) * side(l.a, l.b, q) < 0 && side(p, q, l.a) * side(p, q, l.b) < 0
    }
    /// A wall stands between, with no way through it there. A reading next door says little about this side.
    private func blocked(_ a: SIMD3<Float>, _ b: SIMD3<Float>, floor: Float) -> Bool {
        let p = SIMD2(a.x, a.z), q = SIMD2(b.x, b.z)
        func hit(_ l: Line) -> Bool { l.y > floor && l.y < floor + 2.5 && Self.cross(p, q, l) }
        /// How far along the way from `p` to `q` it meets the line.
        func meets(_ l: Line) -> Float { let w = l.b - l.a, r = q - p, d = r.x * w.y - r.y * w.x; return ((l.a.x - p.x) * w.y - (l.a.y - p.y) * w.x) / d }
        // A door only opens the wall it is in, not the one across the hall.
        let open = ways.filter(hit).map(meets), long = simd_distance(p, q)
        return walls.contains { w in hit(w) && !open.contains { abs($0 - meets(w)) * long < 0.4 } }
    }

    /// Readings are being taken here.
    public mutating func visit(_ p: SIMD3<Float>) {
        if let l = last, simd_distance(l, p) < 0.2 { return }
        last = p
        for i in cells.indices where !done[i] {
            let c = cells[i]
            if Self.above(c, p), Aim.floor(c, p) < Self.reach, !blocked(c, p, floor: c.y) { done[i] = true; version += 1 }
        }
    }

    public var share: Double { cells.isEmpty ? 0 : Double(done.count { $0 }) / Double(done.count) }

    /// Squares that belong to a gap worth walking to, gap by gap.
    public func missed() -> [[Int]] {
        struct Key: Hashable { var x: Int, z: Int }
        let open = cells.indices.filter { !done[$0] }
        var at: [Key: [Int]] = [:]
        func key(_ i: Int) -> Key { Key(x: Int((cells[i].x / Self.step).rounded(.down)), z: Int((cells[i].z / Self.step).rounded(.down))) }
        for i in open { at[key(i), default: []].append(i) }
        var seen = Set<Int>(), out: [[Int]] = []
        for i in open where !seen.contains(i) {
            var group = [i], n = 0; seen.insert(i)
            while n < group.count {
                let a = group[n], k = key(a); n += 1
                for (x, z) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    for b in at[Key(x: k.x + x, z: k.z + z)] ?? [] where !seen.contains(b) && abs(cells[a].y - cells[b].y) < 1 && !blocked(cells[a], cells[b], floor: cells[a].y) { seen.insert(b); group.append(b) }
                }
            }
            if group.count >= Self.least { out.append(group) }
        }
        return out
    }

    /// What was missed, nearest first. Another storey counts as further than anything on this one.
    public func gaps(from p: SIMD3<Float>) -> [Gap] {
        missed().map { g -> (Float, Gap) in
            let near = g.min { Aim.floor(cells[$0], p) < Aim.floor(cells[$1], p) }!, c = cells[near], away = Aim.floor(c, p), here = Self.above(c, p)
            let mid = g.reduce(SIMD3<Float>()) { $0 + cells[$1] } / Float(g.count)
            let room = rooms.filter { $0.p.count == 3 && Self.above(c, $0.p.vec3 + SIMD3(0, 0.3, 0)) }.min { Aim.floor($0.p.vec3, mid) < Aim.floor($1.p.vec3, mid) }
            return (away + (here ? 0 : 1000), Gap(room: room.flatMap { Aim.floor($0.p.vec3, mid) < 4 ? $0.name : nil }, distance: away, upstairs: !here && c.y > p.y - 0.5, downstairs: !here && c.y <= p.y - 0.5))
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}
