import XCTest
@testable import SurveyKit

final class HeardTests: XCTestCase {
    private func line(_ s: String) throws -> ScannerLine { try JSONDecoder().decode(ScannerLine.self, from: Data(s.utf8)) }

    func testLinesBecomeReadingsAtTheTimeTheyWereHeard() throws {
        let nets = try line(#"{"nets":[{"bssid":"a","band":"5","ch":36,"rssi":-50,"width":80,"age":1.5,"ssid":"Home","busy":20,"joined":3}],"took":2.3,"devices":true}"#).heard(at: 100)
        XCTAssertEqual(nets, [Heard(t: 98.5, bssid: "a", band: "5", ch: 36, rssi: -50, ssid: "Home", width: 80, busy: 20, joined: 3)])
        XCTAssertEqual(try line(#"{"device":"d","bssid":"a","band":"2.4","ch":1,"rssi":-60,"age":0.5}"#).heard(at: 10), [Heard(t: 9.5, bssid: "a", device: "d", band: "2.4", ch: 1, rssi: -60)])
        XCTAssertTrue(try line(#"{"ready":"wlan0","bands":["2.4","5"],"channels":38}"#).heard(at: 1).isEmpty)
        XCTAssertEqual(try line(#"{"error":"unplugged"}"#).error, "unplugged")
    }

    func testReadingsWaitForAPlaceAndAreDiscardedWithTheirRoom() {
        var j = Joiner(); j.offset = .zero; j.clock.add(sent: 0, received: 0, phone: 100)
        j.track.add([Pose(seq: 1, t: 101, p: [0, 0, 0], ok: true), Pose(seq: 2, t: 101.4, p: [4, 0, 0], ok: true)])
        j.add([Heard(t: 1.1, bssid: "a", band: "5", ch: 36, rssi: -50), Heard(t: 3, bssid: "b", band: "5", ch: 36, rssi: -50)])
        let out = j.drainHeard(now: 3.1); XCTAssertEqual(out.map(\.bssid), ["a"]); XCTAssertEqual(out[0].p![0], 1, accuracy: 0.01)
        _ = j.discard(since: 102); XCTAssertTrue(j.drainHeard(now: 3.2).isEmpty)
        var s = Survey(name: "", house: UUID(), ownNames: []); s.heard = out; s.discard(since: 2); XCTAssertEqual(s.heard?.count, 1); s.discard(since: 1); XCTAssertEqual(s.heard?.count, 0)
    }

    func testWalksFromBeforeAdaptersStillOpen() throws {
        let old = try JSONEncoder().encode(Survey(name: "x", house: UUID(), ownNames: []))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("heard")); XCTAssertNil(try JSONDecoder().decode(Survey.self, from: old).heard)
    }
}
