import Foundation
import simd

/// Which saved view the phone recognises each room by.
///
/// ARKit forgets old places as a scan grows. After 50 minutes and 13 rooms, the map saved at the
/// end held 2,430 points of the last room and 67 of the first. So each room keeps the map that showed it best.
public struct RoomViews: Codable, Equatable, Sendable {
    public struct View: Codable, Equatable, Sendable {
        /// The map's file. Rooms can share one.
        public var file: UUID
        /// How much of the room it holds.
        public var points: Int
        public init(file: UUID, points: Int) { self.file = file; self.points = points }
    }
    public private(set) var rooms: [UUID: View] = [:]
    public init() {}

    /// Below this a room will probably not be recognised. A guess: the rooms that were lost had 1 to 77.
    public static let enough = 150
    public var files: Set<UUID> { Set(rooms.values.map(\.file)) }

    /// Uses this map for each room it shows clearly better than the one kept so far. Returns whether any did.
    public mutating func offer(_ file: UUID, points: [UUID: Int]) -> Bool {
        var used = false
        for (room, n) in points where n > 0 {
            if let old = rooms[room], Double(n) < Double(old.points) * 1.25 { continue }
            rooms[room] = View(file: file, points: n); used = true
        }
        return used
    }
    public mutating func keep(only ids: Set<UUID>) { rooms = rooms.filter { ids.contains($0.key) } }

    /// How many of a map's points belong to the room with this floor, its walls included.
    public static func count(_ points: [SIMD3<Float>], in floors: [FloorShape]) -> Int {
        let floors = floors.filter { $0.pts.count > 2 }
        return points.count { p in floors.contains { f in
            let y = f.pts[0][1]
            return p.y > y - 0.3 && p.y < y + 2.6 && (Placement.inside(f, p.x, p.z) || edge(f, p.x, p.z) < 0.25)
        } }
    }
    private static func edge(_ f: FloorShape, _ x: Float, _ z: Float) -> Float {
        let p = SIMD2(x, z)
        return f.pts.indices.map { i in
            let a = SIMD2(f.pts[i][0], f.pts[i][2]), q = f.pts[(i + 1) % f.pts.count], d = SIMD2(q[0], q[2]) - a
            let t = simd_length_squared(d) == 0 ? 0 : min(1, max(0, simd_dot(p - a, d) / simd_length_squared(d)))
            return simd_distance(p, a + t * d)
        }.min() ?? .infinity
    }
}

/// The order in which saved views are tried. ARKit compares the camera with one map at a time and never gives up by itself.
public struct ViewSearch: Equatable, Sendable {
    private let order: [UUID?]
    private var at = 0
    /// `nil` stands for the map of the whole house. The place the user named comes first and gets every second turn.
    public init(first: UUID?, others: [UUID?]) {
        let rest = others.filter { $0 != first }
        order = rest.isEmpty ? [first] : rest.flatMap { [first, $0] }
    }
    public var current: UUID? { order[at % order.count] }
    /// Seconds to look before trying the next one. Nil when there is no other.
    public var patience: Double? { order.count < 2 ? nil : at == 0 ? 25 : at % 2 == 0 ? 20 : 10 }
    public mutating func next() { at += 1 }
}
