import simd
import XCTest
@testable import SurveyKit

final class AimTests: XCTestCase {
    /// The lens sideways, tipped down by `tip` and turned left by `yaw`, with the screen rolled by `roll`: a quarter turn for portrait.
    func aim(_ spot: SIMD3<Float>, _ p: SIMD3<Float>, yaw: Float = 0, tip: Float = 0, roll: Float = -.pi / 2) -> Aim {
        var m = simd_float4x4(simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: -tip, axis: [1, 0, 0]) * simd_quatf(angle: roll, axis: [0, 0, 1]))
        m.columns.3 = SIMD4(p, 1)
        let c = roll == 0 ? m.columns.1 : roll == .pi ? -m.columns.1 : -m.columns.0
        return Aim(from: spot, camera: m, top: SIMD3(c.x, c.y, c.z))
    }
    func check(_ a: Aim, _ right: Float, _ ahead: Float, line: UInt = #line) {
        XCTAssertEqual(a.right, right, accuracy: 0.001, line: line); XCTAssertEqual(a.ahead, ahead, accuracy: 0.001, line: line)
    }

    func testTheWayTheUserFacesIsUp() {
        let spot = SIMD3<Float>(2, 1.4, 5)
        check(aim(spot, spot + [0, 0, -0.5]), 0, 0.5)
        check(aim(spot, spot + [0.3, 0, 0]), 0.3, 0)
        // Turned to the left, the same step to the north is now a step to the right.
        check(aim(spot, spot + [0, 0, -0.5], yaw: .pi / 2), 0.5, 0)
    }

    func testStaysPutWhenThePhoneTipsAndIgnoresHeight() {
        for roll: Float in [-.pi / 2, 0, .pi] { for tip: Float in [-1.5, -0.7, 0, 0.7, 1.3, 1.57] { check(aim(.zero, [0.2, -0.9, -0.4], tip: tip, roll: roll), 0.2, 0.4) } }
    }

    func testTargetMovesOnlyForSomeoneWhoStoodStillElsewhere() {
        func stand(_ x: (Int) -> Float) -> Stand { Stand((0..<140).map { [x($0), 0, 0] }) }
        // One step as the scan began, then still.
        var s = stand { $0 < 10 ? Float($0) * 0.1 : 1 }; XCTAssertEqual(s.spot.x, 1); XCTAssertLessThan(s.outside * 10, 140)
        // Wandering off for a while leaves the target where it was.
        s = stand { (60..<90).contains($0) ? 1.5 : 0 }; XCTAssertEqual(s.spot.x, 0); XCTAssertEqual(s.outside, 30)
        s = stand { (60..<70).contains($0) ? 1.5 : 0 }; XCTAssertEqual(s.spot.x, 0); XCTAssertLessThan(s.outside * 10, 140)
    }

    func testZonesMatchTheRuleForAMissedScan() {
        XCTAssertEqual(Aim(right: 0, ahead: 0.5).zone, .good); XCTAssertEqual(Aim(right: 0.7, ahead: 0).zone, .edge)
        XCTAssertEqual(Aim(right: PoseTrack.reach, ahead: 0).zone, .edge); XCTAssertEqual(Aim(right: 0, ahead: -0.81).zone, .out)
        // A phone lowered to the hip has not left the spot.
        var t = PoseTrack(); t.add((0..<100).map { Pose(seq: $0, t: Double($0) / 10, p: [0, $0 < 50 ? 1.5 : 0.6, 0], ok: true) })
        guard case .at = t.rest(from: 0, to: 10) else { return XCTFail() }
    }
}
