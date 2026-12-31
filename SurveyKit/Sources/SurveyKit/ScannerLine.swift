import Foundation

/// One line from Mac/Scanner/scanner.py: a finished sweep, a device it heard, or how it is doing.
public struct ScannerLine: Decodable, Sendable {
    public struct Net: Decodable, Sendable {
        var bssid, band: String, ssid: String?, ch, rssi, width: Int, busy, joined: Int?, age: Double
    }
    public var error: String?
    public var bands: [String]?
    public var nets: [Net]?
    var device, bssid, band: String?, ch, rssi: Int?, age: Double?

    /// The readings in it, at the moment each was heard. `now` is when the line arrived.
    public func heard(at now: Double, sweep: Int? = nil) -> [Heard] {
        if let nets { return nets.map { Heard(t: now - $0.age, bssid: $0.bssid, band: $0.band, ch: $0.ch, rssi: $0.rssi, ssid: $0.ssid, width: $0.width, busy: $0.busy, joined: $0.joined, sweep: sweep) } }
        guard let device, let bssid, let band, let ch, let rssi, let age else { return [] }
        return [Heard(t: now - age, bssid: bssid, device: device, band: band, ch: ch, rssi: rssi)]
    }
}
