import Foundation
import simd

// All positions are metres in the house frame: the AR session's world, y up.
// These types are also the JSON the viewer reads, so names are kept short.

public struct Surface: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case wall, door, window, opening }
    public var kind: Kind
    /// Column-major transform of the surface centre; x is width, y is height.
    public var m: [Float]
    public var w: Float
    public var h: Float
    public init(kind: Kind, m: simd_float4x4, w: Float, h: Float) {
        self.kind = kind; self.m = m.flat; self.w = w; self.h = h
    }
}

public struct FloorShape: Codable, Equatable, Sendable {
    public var pts: [[Float]]
    public init(pts: [SIMD3<Float>]) { self.pts = pts.map(\.array) }
}

public struct Furniture: Codable, Equatable, Sendable {
    public var kind: String
    public var m: [Float]
    public var size: [Float]
    public init(kind: String, m: simd_float4x4, size: SIMD3<Float>) {
        self.kind = kind; self.m = m.flat; self.size = size.array
    }
}

public struct RoomLabel: Codable, Equatable, Sendable {
    public var name: String
    public var p: [Float]
    public init(name: String, p: SIMD3<Float>) { self.name = name; self.p = p.array }
}

public struct House: Codable, Equatable, Sendable {
    public var id: UUID
    public var scanned: Date
    /// Typed on the phone. Optional, because an older app does not send it.
    public var name: String?
    public var surfaces: [Surface]
    public var floors: [FloorShape]
    public var furniture: [Furniture]
    public var rooms: [RoomLabel]
    public init(id: UUID = UUID(), scanned: Date = Date(), surfaces: [Surface], floors: [FloorShape],
                furniture: [Furniture], rooms: [RoomLabel]) {
        self.id = id; self.scanned = scanned; self.surfaces = surfaces
        self.floors = floors; self.furniture = furniture; self.rooms = rooms
    }
    public var title: String { name ?? "House scan, \(scanned.formatted(date: .abbreviated, time: .shortened))" }
}

public struct Pose: Codable, Equatable, Sendable {
    public var seq: Int
    /// Phone uptime, seconds.
    public var t: Double
    public var p: [Float]
    /// True when tracking is normal and the position is in the house frame.
    public var ok: Bool
    public init(seq: Int, t: Double, p: SIMD3<Float>, ok: Bool) {
        self.seq = seq; self.t = t; self.p = p.array; self.ok = ok
    }
}

/// One reading of the connected network, several times a second.
public struct LiveSample: Codable, Equatable, Sendable, Placed {
    /// Uptime of the device that recorded it, seconds.
    public var t: Double
    public var p: [Float]?
    /// Nil when only lag was measured, which is most of the time on a phone without a Mac.
    public var rssi: Int?
    public var noise: Int
    public var tx: Double
    public var ch: Int
    public var band: String
    public var bssid: String?
    /// Median gateway round trip in ms; nil if every ping was lost.
    public var rtt: Double?
    public var sent: Int
    public var lost: Int
    public init(t: Double, p: [Float]? = nil, rssi: Int?, noise: Int, tx: Double, ch: Int, band: String,
                bssid: String?, rtt: Double?, sent: Int, lost: Int) {
        self.t = t; self.p = p; self.rssi = rssi; self.noise = noise; self.tx = tx; self.ch = ch
        self.band = band; self.bssid = bssid; self.rtt = rtt; self.sent = sent; self.lost = lost
    }
}

public struct Network: Codable, Equatable, Sendable {
    public var ssid: String?
    public var bssid: String?
    public var ch: Int
    public var band: String
    /// Channel width in MHz.
    public var width: Int
    public var rssi: Int
    public init(ssid: String?, bssid: String?, ch: Int, band: String, width: Int, rssi: Int) {
        self.ssid = ssid; self.bssid = bssid; self.ch = ch; self.band = band; self.width = width; self.rssi = rssi
    }
}

/// A place the user held still for an all-band scan and speed test.
public struct Stop: Codable, Equatable, Sendable {
    public var p: [Float]
    public var nets: [Network]
    public var down: Double?
    /// The access point the speed test ran through.
    public var bssid: String?
    /// Mac uptime when it began, so it can be thrown away with its room.
    public var t: Double?
    public init(p: [Float], nets: [Network], down: Double?, bssid: String?, t: Double?) { self.p = p; self.nets = nets; self.down = down; self.bssid = bssid; self.t = t }
}

/// Something a USB Wi-Fi adapter heard while the user kept walking: a network, or one of the
/// user's own devices talking to `bssid`.
public struct Heard: Codable, Equatable, Sendable, Placed {
    public var t: Double
    public var p: [Float]?
    public var bssid: String
    public var device: String?
    public var band: String
    public var ch: Int
    public var rssi: Int
    public var ssid: String?
    public var width: Int?
    /// How much of the time the access point says its channel is in use, in percent, and how many devices have joined it.
    public var busy: Int?
    public var joined: Int?
    /// Networks heard in one round over the channels share this.
    public var sweep: Int?
    public init(t: Double, p: [Float]? = nil, bssid: String, device: String? = nil, band: String, ch: Int, rssi: Int,
                ssid: String? = nil, width: Int? = nil, busy: Int? = nil, joined: Int? = nil, sweep: Int? = nil) {
        self.t = t; self.p = p; self.bssid = bssid; self.device = device; self.band = band; self.ch = ch; self.rssi = rssi
        self.ssid = ssid; self.width = width; self.busy = busy; self.joined = joined; self.sweep = sweep
    }
}

/// A reading that gets its place from the phone afterwards.
public protocol Placed {
    var t: Double { get }
    var p: [Float]? { get set }
}

public struct AccessPoint: Codable, Equatable, Sendable {
    public var name: String
    public var p: [Float]
    /// Mac uptime when marked during this walk.
    public var t: Double?
    public init(name: String, p: [Float]) { self.name = name; self.p = p }
}

public struct Survey: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var date: Date
    public var house: UUID
    public var ownNames: [String]
    /// Set when this walk was meant for one band only.
    public var band: String?
    /// True when the phone recorded it alone. Only the device that recorded a walk may add to it,
    /// so the two copies can never drift apart.
    public var phone: Bool?
    public var live: [LiveSample] = []
    public var stops: [Stop] = []
    public var aps: [AccessPoint] = []
    public var path: [[Float]] = []
    /// From a USB Wi-Fi adapter. Nil on walks without one.
    public var heard: [Heard]?
    /// Removes everything recorded at or after a Mac time.
    public mutating func discard(since t: Double) {
        live.removeAll { $0.t >= t }
        stops.removeAll { ($0.t ?? -.infinity) >= t }
        aps.removeAll { ($0.t ?? -.infinity) >= t }
        heard?.removeAll { $0.t >= t }
    }
    /// Uptimes mean nothing after a restart, so readings from an earlier sitting are
    /// moved out of reach of `discard`.
    public mutating func sealed() -> Survey {
        for i in live.indices { live[i].t -= 1e9 }
        for i in stops.indices { stops[i].t = nil }
        for i in aps.indices { aps[i].t = nil }
        for i in (heard ?? []).indices { heard![i].t -= 1e9 }
        return self
    }
    public init(id: UUID = UUID(), name: String, date: Date = Date(), house: UUID, ownNames: [String]) {
        self.id = id; self.name = name; self.date = date; self.house = house; self.ownNames = ownNames
    }
}

public extension SIMD3 where Scalar == Float { var array: [Float] { [x, y, z] } }
public extension Array where Element == Float { var vec3: SIMD3<Float> { SIMD3(self[0], self[1], self[2]) } }
public extension simd_float4x4 {
    var flat: [Float] { [columns.0, columns.1, columns.2, columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] } }
    var position: SIMD3<Float> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }
    func apply(_ p: SIMD3<Float>) -> SIMD3<Float> { let r = self * SIMD4(p, 1); return SIMD3(r.x, r.y, r.z) }
}
