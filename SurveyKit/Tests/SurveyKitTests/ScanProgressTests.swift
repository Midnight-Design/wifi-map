import XCTest
@testable import SurveyKit

final class ScanProgressTests: XCTestCase {
    let plan = ScanStep.plan([3, 11, 0.8])
    func state(_ hold: String?, _ step: ScanStep? = nil, stops: Int = 0, saved: Bool? = nil) -> WalkState {
        var s = WalkState(); s.walking = true; s.holdStill = hold; s.step = step; s.stops = stops; s.scanned = saved.map { ScanResult(id: plan[0].id, saved: $0) }; return s
    }
    /// Every value drawn from `a` to `b`, checked to never step back or jump.
    @discardableResult func smooth(_ r: ScanRing, _ a: Double, _ b: Double, from: Double) -> Double {
        var last = from
        for t in stride(from: a, through: b, by: 1 / 30) {
            let f = r.fill(t); XCTAssertGreaterThanOrEqual(f, last - 1e-9); XCTAssertLessThan(f - last, 0.05); last = f
        }
        return last
    }

    func testFillsSmoothlyAcrossStepsAndClosesOnlyWhenSaved() {
        var r = ScanRing(); r.follow(state("a", plan[0]), now: 100)
        var f = smooth(r, 100, 103, from: 0)
        r.follow(state("b", plan[1]), now: 103); f = smooth(r, 103, 111, from: f)
        // The scan came back early.
        r.follow(state("c", plan[2]), now: 111); f = smooth(r, 111, 111.6, from: f)
        XCTAssertLessThan(f, 1)
        r.follow(state(nil, stops: 1, saved: true), now: 111.6)
        XCTAssertEqual(r.phase, .saved); XCTAssertEqual(r.fill(111.6), f, accuracy: 0.02); XCTAssertEqual(r.fill(111.6 + ScanRing.closing), 1)
    }

    func testAScanThatRunsLongNeverLooksFinished() {
        for i in 0..<3 {
            var r = ScanRing(); r.follow(state("a", plan[i]), now: 0)
            XCTAssertLessThanOrEqual(r.fill(500), ScanStep.brim)
        }
    }

    func testRepeatedStatesDoNotDisturbTheRing() {
        var r = ScanRing(), s = plan[1]; r.follow(state("a", s), now: 0); let calm = r
        s.spent = 1.2; r.follow(state("a", s), now: 1)
        XCTAssertEqual(r, calm)
    }

    func testAFailedScanStaysOpenWhereItStopped() {
        var r = ScanRing(); r.follow(state("a", plan[1], stops: 4), now: 0)
        let f = r.fill(5); r.follow(state(nil, stops: 5, saved: false), now: 5)   // kept in memory, but the disk was full
        XCTAssertEqual(r.phase, .failed); XCTAssertEqual(r.fill(5), f, accuracy: 1e-9); XCTAssertEqual(r.fill(60), f, accuracy: 1e-9)
    }

    func testACancelledScanJustGoesAway() {
        var r = ScanRing(); r.follow(state("a", plan[1], stops: 4), now: 0); r.follow(state(nil, stops: 4), now: 5)
        XCTAssertEqual(r.phase, .idle)
        r.follow(state("a", plan[1]), now: 6); r.follow(WalkState(), now: 7)
        XCTAssertEqual(r.phase, .idle)
    }

    func testASavedScanThatIsThrownAwayStopsCelebrating() {
        var r = ScanRing(); r.follow(state("c", plan[2]), now: 0); r.follow(state(nil, stops: 1, saved: true), now: 1)
        r.follow(state(nil, stops: 1, saved: true), now: 1.1); XCTAssertEqual(r.phase, .saved)
        r.follow(state(nil), now: 1.2); XCTAssertEqual(r.phase, .idle)
    }

    func testJoiningPartwayStartsPartway() {
        var r = ScanRing(), s = plan[1]; s.spent = 5; r.follow(state("a", s), now: 50)
        XCTAssertEqual(r.fill(50), s.fill(5), accuracy: 1e-9)
    }

    func testOldAndNewAppsUnderstandEachOther() throws {
        let new = try JSONEncoder().encode(state("a", plan[0]))
        XCTAssertEqual(try JSONDecoder().decode(WalkState.self, from: new).step, plan[0])
        // An old app's state has no step, so the ring runs on its countdown and ignores the step names.
        var j = try JSONSerialization.jsonObject(with: new) as! [String: Any]; j["step"] = nil; j["holdLeft"] = 14
        let old = try JSONDecoder().decode(WalkState.self, from: JSONSerialization.data(withJSONObject: j))
        var r = ScanRing(); r.follow(old, now: 0); let f = smooth(r, 0, 5, from: 0)
        XCTAssertGreaterThan(f, 0.25)
        var next = old; next.holdStill = "b"; next.holdLeft = 9; r.follow(next, now: 5)
        XCTAssertEqual(r.fill(5), f, accuracy: 0.01)
        var end = next; end.holdStill = nil; var bad = r; bad.follow(end, now: 9); XCTAssertEqual(bad.phase, .failed)
        end.stops += 1; r.follow(end, now: 9); XCTAssertEqual(r.phase, .saved)
    }

    func testANewScanStartsTheRingAgainEvenIfTheLastEndWasMissed() {
        var r = ScanRing(); r.follow(state("c", plan[2]), now: 0); XCTAssertGreaterThan(r.fill(1), 0.7)
        let next = ScanStep.plan([3, 11, 0.8]); r.follow(state("a", next[0], stops: 1, saved: true), now: 1)
        XCTAssertLessThan(r.fill(1), 0.01)
        r.follow(state(nil, stops: 1, saved: true), now: 2); XCTAssertEqual(r.phase, .idle)   // that result was the other scan's
    }
}
