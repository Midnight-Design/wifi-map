import simd
import XCTest
@testable import SurveyKit

final class CoverageTests: XCTestCase {
    /// Two rooms of 4 by 4 metres side by side, with a door between them at z = 1, and one upstairs.
    private func house(door: Bool = true) -> House {
        func at(_ x: Float, _ z: Float, turned: Bool = false) -> simd_float4x4 {
            var m = matrix_identity_float4x4; if turned { m.columns.0 = [0, 0, 1, 0]; m.columns.2 = [-1, 0, 0, 0] }; m.columns.3 = [x, 1.2, z, 1]; return m
        }
        func floor(_ x: Float, _ y: Float) -> FloorShape { FloorShape(pts: [[x, y, 0], [x + 4, y, 0], [x + 4, y, 4], [x, y, 4]]) }
        return House(surfaces: [Surface(kind: .wall, m: at(4, 2, turned: true), w: 4, h: 2.4)] + (door ? [Surface(kind: .door, m: at(4, 1, turned: true), w: 0.9, h: 2)] : []),
                     floors: [floor(0, 0), floor(4, 0), floor(0, 2.8)], furniture: [],
                     rooms: [RoomLabel(name: "Kitchen", p: [2, 1, 2]), RoomLabel(name: "Office", p: [6, 1, 2]), RoomLabel(name: "Bedroom", p: [2, 3.8, 2])])
    }
    private func walk(_ c: inout Coverage, _ x: ClosedRange<Float>, y: Float = 1.2) { for a in stride(from: x.lowerBound, through: x.upperBound, by: 0.5) { for z in stride(from: Float(0.5), through: 3.5, by: 1) { c.visit([a, y, z]) } } }

    func testNamesWhatIsLeftNearestFirst() {
        var c = Coverage(house()); XCTAssertEqual(c.share, 0); walk(&c, 0.5...3.5)
        let g = c.gaps(from: [2, 1.2, 2]); XCTAssertEqual(g.map(\.room), ["Office", "Bedroom"]); XCTAssertTrue(g[1].upstairs); XCTAssertFalse(g[0].upstairs || g[0].downstairs)
        walk(&c, 4.5...7.5); walk(&c, 0.5...3.5, y: 4); XCTAssertEqual(c.gaps(from: [2, 4, 2]), []); XCTAssertEqual(c.share, 1)
    }
    func testAReadingDoesNotCountThroughAWall() {
        var shut = Coverage(house(door: false)), open = Coverage(house())
        for z in stride(from: Float(0.25), through: 3.75, by: 0.5) { shut.visit([3.7, 1.2, z]); open.visit([3.7, 1.2, z]) }
        XCTAssertFalse(zip(shut.cells, shut.done).contains { $0.x > 4 && $1 }); XCTAssertTrue(zip(open.cells, open.done).contains { $0.x > 4 && $1 })
    }
    func testADoorOnlyOpensItsOwnWall() {
        // A hall one metre wide: a door on this side, a solid wall on the other.
        var h = house(); var m = matrix_identity_float4x4; m.columns.0 = [0, 0, 1, 0]; m.columns.2 = [-1, 0, 0, 0]; m.columns.3 = [4.6, 1.2, 2, 1]
        h.surfaces.append(Surface(kind: .wall, m: m, w: 4, h: 2.4)); var c = Coverage(h); c.visit([3.8, 1.2, 1])
        XCTAssertTrue(zip(c.cells, c.done).contains { $0.x > 4 && $0.x < 4.6 && $1 }); XCTAssertFalse(zip(c.cells, c.done).contains { $0.x > 4.6 && $1 })
    }
    func testBrokenFloorsAreLeftOut() {
        var h = house(); h.floors = [FloorShape(pts: [[0, 0, 0], [.infinity, 0, 0], [1, 0, 1]]), FloorShape(pts: [[0, 0, 0], [.nan, 0, 0], [1, 0, 1]]), FloorShape(pts: [[0, 0, 0], [900, 0, 0], [1, 0, 1]])]
        XCTAssertTrue(Coverage(h).cells.isEmpty); XCTAssertEqual(Coverage(h).share, 0); XCTAssertEqual(Coverage(h).gaps(from: [0, 1, 0]), [])
    }
    func testSmallLeftoversAreIgnored() {
        var c = Coverage(house()); walk(&c, 0.5...7.5); walk(&c, 0.5...2, y: 4)   // leaves a narrow strip upstairs
        XCTAssertLessThan(c.share, 1); XCTAssertEqual(c.gaps(from: [2, 4, 2]).count, c.missed().count); XCTAssertTrue(c.missed().allSatisfy { $0.count >= 6 })
    }
}
