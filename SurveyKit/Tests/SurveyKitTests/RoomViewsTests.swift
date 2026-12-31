import Foundation
import simd
import Testing
@testable import SurveyKit

struct RoomViewsTests {
    let kitchen = UUID(), bedroom = UUID()

    @Test func anEarlyRoomKeepsTheMapThatShowedIt() {
        var v = RoomViews(); let early = UUID(), late = UUID()
        let r1 = v.offer(early, points: [kitchen: 1500]); #expect(r1)
        let r2 = v.offer(late, points: [kitchen: 67, bedroom: 2430]); #expect(r2)
        #expect(v.rooms[kitchen] == .init(file: early, points: 1500))
        #expect(v.rooms[bedroom]?.file == late)
        #expect(v.files == [early, late])
    }
    @Test func onlyAClearlyBetterMapReplacesOne() {
        var v = RoomViews(); let a = UUID(), b = UUID(), c = UUID()
        _ = v.offer(a, points: [kitchen: 1000])
        let r3 = v.offer(b, points: [kitchen: 1100]); #expect(!r3)
        let r4 = v.offer(c, points: [kitchen: 1300]); #expect(r4)
        #expect(v.files == [c])
        let r5 = v.offer(b, points: [bedroom: 0]); #expect(!r5)
    }
    @Test func roomsThatWereThrownAwayLoseTheirMap() {
        var v = RoomViews(); let a = UUID(), b = UUID()
        _ = v.offer(a, points: [kitchen: 10]); _ = v.offer(b, points: [bedroom: 10])
        v.keep(only: [bedroom])
        #expect(v.files == [b])
    }
    @Test func countsARoomWithItsWallsAndNotTheOneAbove() {
        let f = FloorShape(pts: [[0, 0, 0], [4, 0, 0], [4, 0, 3], [0, 0, 3]])
        let inside = SIMD3<Float>(2, 1, 1), wall = SIMD3<Float>(4.1, 1, 1), next = SIMD3<Float>(5, 1, 1), above = SIMD3<Float>(2, 3.5, 1)
        #expect(RoomViews.count([inside, wall, next, above], in: [f]) == 2)
        #expect(RoomViews.count([inside], in: []) == 0)
    }
    @Test func theNamedRoomGetsEverySecondTurn() {
        let hall = UUID(); var s = ViewSearch(first: kitchen, others: [kitchen, bedroom, hall])
        var seen: [UUID?] = []; for _ in 0..<5 { seen.append(s.current); s.next() }
        #expect(seen == [kitchen, bedroom, kitchen, hall, kitchen])
    }
    @Test func oneMapIsNeverRestarted() {
        #expect(ViewSearch(first: nil, others: []).patience == nil)
        #expect(ViewSearch(first: nil, others: [nil]).patience == nil)
        #expect(ViewSearch(first: nil, others: [kitchen]).patience != nil)
    }
}
