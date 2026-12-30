import Foundation
import RoomPlan
import SurveyKit
import simd

enum HouseBuilder {
    /// Merges rooms with Apple's builder. If that refuses (too large, or rooms it
    /// cannot join), the rooms still share one coordinate system, so use them as they are.
    static func build(_ rooms: [CapturedRoom], id: UUID, base: House?) async -> (house: House, merged: Bool) {
        var r = await build(rooms, id: id)
        if let base {
            r.house.surfaces += base.surfaces; r.house.floors += base.floors
            r.house.furniture += base.furniture; r.house.rooms += base.rooms
        }
        return r
    }
    private static func build(_ rooms: [CapturedRoom], id: UUID) async -> (house: House, merged: Bool) {
        if rooms.count > 1, let s = try? await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: rooms),
           sameFrame(rooms.flatMap(\.walls), s.walls) {
            return (house(id, s.walls, s.doors, s.windows, s.openings, s.floors, s.objects, s.sections), true)
        }
        return (plain(rooms, id: id), rooms.count == 1)
    }

    static func surfaces(_ r: CapturedRoom) -> [SurveyKit.Surface] { plain([r], id: UUID()).surfaces }

    /// The rooms side by side, exactly where they were scanned.
    static func plain(_ rooms: [CapturedRoom], id: UUID) -> House {
        house(id, rooms.flatMap(\.walls), rooms.flatMap(\.doors), rooms.flatMap(\.windows), rooms.flatMap(\.openings),
                      rooms.flatMap(\.floors), rooms.flatMap(\.objects), rooms.flatMap(\.sections))
    }

    /// The walk is recorded in the rooms' coordinates, so a merged house that
    /// was moved or turned would put every reading in the wrong place.
    private static func sameFrame(_ a: [CapturedRoom.Surface], _ b: [CapturedRoom.Surface]) -> Bool {
        func box(_ w: [CapturedRoom.Surface]) -> (SIMD3<Float>, SIMD3<Float>) {
            w.reduce((SIMD3(repeating: .infinity), SIMD3(repeating: -.infinity))) { (simd_min($0.0, $1.transform.position), simd_max($0.1, $1.transform.position)) }
        }
        let p = box(a), q = box(b)
        return !b.isEmpty && simd_distance(p.0, q.0) < 1.5 && simd_distance(p.1, q.1) < 1.5
    }

    private static func house(_ id: UUID, _ walls: [CapturedRoom.Surface], _ doors: [CapturedRoom.Surface], _ windows: [CapturedRoom.Surface],
                              _ openings: [CapturedRoom.Surface], _ floors: [CapturedRoom.Surface], _ objects: [CapturedRoom.Object],
                              _ sections: [CapturedRoom.Section]) -> House {
        func s(_ list: [CapturedRoom.Surface], _ k: SurveyKit.Surface.Kind) -> [SurveyKit.Surface] {
            list.map { .init(kind: k, m: $0.transform, w: $0.dimensions.x, h: $0.dimensions.y) }
        }
        return House(
            id: id,
            surfaces: s(walls, .wall) + s(doors, .door) + s(windows, .window) + s(openings, .opening),
            floors: floors.map { f in
                var c = f.polygonCorners
                if c.count < 3 { let w = f.dimensions.x / 2, h = f.dimensions.y / 2; c = [[-w, -h, 0], [w, -h, 0], [w, h, 0], [-w, h, 0]] }
                return FloorShape(pts: c.map { f.transform.apply($0) })
            },
            furniture: objects.map { Furniture(kind: "\($0.category)", m: $0.transform, size: $0.dimensions) },
            rooms: sections.compactMap { r in name(r.label).map { RoomLabel(name: $0, p: r.center) } })
    }
    private static func name(_ l: CapturedRoom.Section.Label) -> String? {
        switch l {
        case .livingRoom: "Living room"; case .bedroom: "Bedroom"; case .bathroom: "Bathroom"
        case .kitchen: "Kitchen"; case .diningRoom: "Dining room"; default: nil
        }
    }
}
