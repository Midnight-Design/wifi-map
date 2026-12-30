import XCTest
import simd
@testable import SurveyKit

final class FusionTests: XCTestCase {
    func pose(_ s: Int, _ t: Double, _ x: Float, ok: Bool = true) -> Pose { Pose(seq: s, t: t, p: [x, 1.2, 0], ok: ok) }
    func sample(_ t: Double) -> LiveSample {
        LiveSample(t: t, rssi: -50, noise: -90, tx: 800, ch: 37, band: "6", bssid: nil, rtt: 3, sent: 10, lost: 0)
    }

    func testClockPrefersShortestRoundTrip() {
        var c = ClockSync()
        c.add(sent: 0, received: 1.0, phone: 500.9)
        c.add(sent: 2, received: 2.002, phone: 502.001)
        XCTAssertEqual(c.offset!, 500, accuracy: 1e-6)
    }

    func testInterpolatesAndRefusesGapsAndBadTracking() {
        var t = PoseTrack()
        t.add([pose(0, 10, 0), pose(1, 10.2, 1), pose(2, 12, 5), pose(3, 12.1, 6, ok: false)])
        XCTAssertEqual(t.position(at: 10.1)!.x, 0.5, accuracy: 1e-4)
        XCTAssertNil(t.position(at: 11))
        XCTAssertNil(t.position(at: 12.05))
        XCTAssertNil(t.position(at: 9))
        XCTAssertNil(t.position(at: 13))
    }

    func testResentPosesAreNotDuplicated() {
        var t = PoseTrack()
        t.add([pose(0, 1, 0), pose(1, 2, 0)]); t.add([pose(1, 2, 0), pose(2, 3, 0)])
        XCTAssertEqual(t.poses.map(\.seq), [0, 1, 2])
    }

    func testJoinerWaitsThenPlacesAndDropsUnplaceable() {
        var j = Joiner()
        j.clock.add(sent: 0, received: 0, phone: 100)
        j.add(sample(5.05))
        XCTAssertTrue(j.drain(now: 5.1).isEmpty)
        j.track.add([pose(0, 105, 0), pose(1, 105.1, 1)])
        let out = j.drain(now: 5.2)
        XCTAssertEqual(out[0].p![0], 0.5, accuracy: 1e-3)
        XCTAssertEqual(out[0].p![1], 1.05, accuracy: 1e-3)
        j.track.add([pose(2, 109, 2)])
        j.add(sample(7))
        XCTAssertTrue(j.drain(now: 9).isEmpty)
        XCTAssertEqual(j.dropped, 1)
    }

    func testMarkerRecoversTurnedAndShiftedSession() {
        let tilt = simd_float4x4(simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))
        var known = simd_float4x4(simd_quatf(angle: 0.4, axis: [0, 1, 0])) * tilt
        known.columns.3 = [3, 1.5, -2, 1]
        var truth = simd_float4x4(simd_quatf(angle: -1.1, axis: [0, 1, 0]))
        truth.columns.3 = [7, 0.2, 4, 1]
        let fix = MarkerFix.full(known: known, seen: truth.inverse * known)
        let q = SIMD3<Float>(8, 1, 9)
        XCTAssertLessThan(simd_distance(fix.apply(truth.inverse.apply(q)), q), 1e-3)
    }

    func testShiftKeepsHeadingAndLandsOnMarker() {
        var known = matrix_identity_float4x4; known.columns.3 = [1, 1, 1, 1]
        var seen = simd_float4x4(simd_quatf(angle: 0.1, axis: [0, 1, 0])); seen.columns.3 = [1.3, 1, 1, 1]
        let f = MarkerFix.shift(current: matrix_identity_float4x4, known: known, seen: seen)
        XCTAssertLessThan(simd_distance(f.apply(seen.position), known.position), 1e-5)
        XCTAssertEqual(f.columns.0.x, 1)
    }

    func testFramerHandlesSplitAndJoinedMessages() throws {
        var f = Framer()
        let a = try Framer.frame(PhoneMessage.pong(id: 1, phone: 2)), b = try Framer.frame(PhoneMessage.hello(device: "x\ny"))
        let all = a + b
        XCTAssertEqual(f.feed(all.prefix(7), as: PhoneMessage.self).count, 0)
        XCTAssertEqual(f.feed(all.dropFirst(7), as: PhoneMessage.self).count, 2)
    }

    func testRedoingARoomForgetsOnlyThatRoom() {
        var j = Joiner(); j.clock.add(sent: 0, received: 0, phone: 100)
        j.track.add((0..<100).map { pose($0, 100 + Double($0) / 10, 0) })
        var s = Survey(name: "x", house: UUID(), ownNames: [])
        s.live = [sample(1), sample(6)]
        s.stops = [Stop(p: [0, 0, 0], nets: [], down: nil, bssid: nil, t: 2), Stop(p: [0, 0, 0], nets: [], down: nil, bssid: nil, t: 7)]
        var old = AccessPoint(name: "earlier walk", p: [0, 0, 0]), new = old; old.t = nil; new.t = 8; s.aps = [old, new]
        j.add(sample(9))
        s.discard(since: j.discard(since: 105)!)
        XCTAssertEqual(s.live.map(\.t), [1]); XCTAssertEqual(s.stops.map(\.t), [2]); XCTAssertEqual(s.aps.count, 1)
        XCTAssertTrue(j.drain(now: 50).isEmpty); XCTAssertEqual(j.dropped, 0)
        XCTAssertNil(j.position(macTime: 6)); XCTAssertNotNil(j.position(macTime: 3))
        j.track.add([pose(200, 120, 1), pose(201, 120.1, 1)])
        XCTAssertNotNil(j.position(macTime: 20.05))
    }

    func testRoomOnTopOfAnotherIsCaughtButNeighboursAndUpstairsAreNot() {
        func box(_ x: Float, _ z: Float, _ y: Float = 0) -> [FloorShape] { [FloorShape(pts: [[x, y, z], [x + 4, y, z], [x + 4, y, z + 3], [x, y, z + 3]])] }
        XCTAssertGreaterThan(Placement.overlap(box(0.5, 0.3), on: box(0, 0)), 0.7)
        XCTAssertLessThan(Placement.overlap(box(3.9, 0), on: box(0, 0)), 0.1)
        XCTAssertEqual(Placement.overlap(box(0, 0, 2.8), on: box(0, 0)), 0)
        XCTAssertEqual(Placement.overlap(box(0, 0), on: []), 0)
    }

    func testCoordinateRestartIsAJumpButWalkingIsNot() {
        var a = matrix_identity_float4x4; a.columns.3 = [3, 0, 2, 1]
        var walk = a; walk.columns.3.x += 0.15
        XCTAssertFalse(Placement.jumped(a, walk, seconds: 0.1))
        XCTAssertTrue(Placement.jumped(a, matrix_identity_float4x4, seconds: 0.1))
        let turned = simd_float4x4(simd_quatf(angle: 2, axis: [0, 1, 0]))
        XCTAssertTrue(Placement.jumped(matrix_identity_float4x4, turned, seconds: 0.1))
        XCTAssertFalse(Placement.jumped(matrix_identity_float4x4, simd_float4x4(simd_quatf(angle: 0.4, axis: [0, 1, 0])), seconds: 0.1))
    }

    func testKnowsWhichRoomAndStorey() {
        let down = [FloorShape(pts: [[0, 0, 0], [4, 0, 0], [4, 0, 3], [0, 0, 3]])], up = [FloorShape(pts: [[0, 2.8, 0], [4, 2.8, 0], [4, 2.8, 3], [0, 2.8, 3]])]
        XCTAssertTrue(Placement.isIn(down, [1, 1.3, 1])); XCTAssertFalse(Placement.isIn(up, [1, 1.3, 1]))
        XCTAssertTrue(Placement.isIn(up, [1, 4.1, 1])); XCTAssertFalse(Placement.isIn(down, [1, 4.1, 1]))
        XCTAssertFalse(Placement.isIn(down, [5, 1.3, 1]))
    }

    func testAScanKeepsItsPlaceThroughDropouts() {
        func track(_ f: (Double) -> (x: Float, ok: Bool)?) -> PoseTrack {
            var t = PoseTrack(); t.add((0..<260).compactMap { i in let s = Double(i) / 10; return f(s).map { Pose(seq: i, t: s, p: SIMD3($0.x, 0, 0), ok: $0.ok) } }); return t
        }
        // Tracking lost at both the first and last instant, as happens when the phone is lowered.
        XCTAssertEqual(track { s in (2, !(4.5...6).contains(s) && !(15...17).contains(s)) }.rest(from: 5, to: 16), .at([2, 0, 0]))
        // Lost for the whole scan, back in the same place after.
        XCTAssertEqual(track { s in (2, s < 4.5 || s > 17) }.rest(from: 5, to: 16), .at([2, 0, 0]))
        XCTAssertEqual(track { s in (s < 10 ? 2 : 5, s < 4.5 || s > 17) }.rest(from: 5, to: 16), .moved)
        XCTAssertEqual(track { s in (s < 9 ? 2 : 5, true) }.rest(from: 5, to: 16), .moved)
        // Up to 1.4 m between two spots, but never more than 0.7 m from where it began.
        XCTAssertEqual(track { s in (s < 6 ? 2 : s < 12 ? 2.7 : 1.3, true) }.rest(from: 5, to: 16), .at([2.7, 0, 0]))
        XCTAssertEqual(track { s in (s < 6 ? 2 : s < 11 ? 2.9 : 1.1, true) }.rest(from: 5, to: 16), .moved)
        // The last batch has not arrived yet.
        XCTAssertEqual(track { s in s < 15.6 ? (2, true) : nil }.rest(from: 5, to: 16), .at([2, 0, 0]))
        XCTAssertEqual(track { s in (2, s < 4.5) }.rest(from: 5, to: 16), .unknown)
        XCTAssertTrue(track { s in (2, s < 22) }.placed(since: 21)); XCTAssertFalse(track { s in (2, s < 22) }.placed(since: 23))
    }

    func testChannelBands() {
        XCTAssertEqual([1, 6, 11, 36, 144, 149, 165].map { Channel.band($0, six: false) }, ["2.4", "2.4", "2.4", "5", "5", "5", "5"])
        XCTAssertEqual([1, 6, 37, 149, 233].map { Channel.band($0, six: true) }, ["6", "2.4", "6", "6", "6"])
        // These exist only in 6 GHz, so the answer never depends on the setting.
        XCTAssertEqual(Channel.band(37, six: false), "6"); XCTAssertFalse(Channel.unclear(37)); XCTAssertFalse(Channel.unclear(36))
        XCTAssertNil(Channel.band(0, six: false))
        XCTAssertEqual(["-52", "-52 dBm", "\u{2212}52", "Channel 149", "-61.5"].map(Channel.number), [-52, -52, -52, 149, -61])
        XCTAssertNil(Channel.number("none"))
        XCTAssertEqual(Channel.address("2:11:A:33:4:55"), "02:11:0a:33:04:55"); XCTAssertNil(Channel.address("none"))
    }

    func testWalkWithoutSignalSurvivesTheTrip() throws {
        var s = Survey(name: "Phone", house: UUID(), ownNames: [])
        s.live = [LiveSample(t: 1, p: [0, 1, 0], rssi: nil, noise: 0, tx: 0, ch: 0, band: "", bssid: nil, rtt: 4, sent: 2, lost: 0)]
        var f = Framer(); let got = f.feed(try Framer.frame(PhoneMessage.walk(s)), as: PhoneMessage.self)
        guard case let .walk(back)? = got.first else { return XCTFail("not a walk") }
        XCTAssertEqual(back, s)
    }
}
