import CoreWLAN
import Foundation
import SurveyKit

final class Radio: Ears, @unchecked Sendable {
    private let client = CWWiFiClient.shared()
    private var wifi: CWInterface? { client.interface() }
    private let scanQueue = DispatchQueue(label: "scan")
    var network: String? { wifi?.ssid() }
    var accessPoint: String? { wifi?.bssid() }
    var onWiFi: Bool { wifi.map { $0.wlanChannel() != nil && $0.rssiValue() != 0 } ?? false }

    static func band(_ b: CWChannelBand) -> String? {
        switch b { case .band2GHz: "2.4"; case .band5GHz: "5"; case .band6GHz: "6"; default: nil }
    }
    static func width(_ w: CWChannelWidth) -> Int {
        switch w { case .width40MHz: 40; case .width80MHz: 80; case .width160MHz: 160; default: 20 }
    }

    func read(_ p: (times: [Double], lost: Int)) -> LiveSample? {
        guard let w = wifi, let c = w.wlanChannel(), let b = Self.band(c.channelBand), w.rssiValue() != 0 else {
            // Off Wi-Fi altogether: the lost pings are the reading.
            guard !p.times.isEmpty || p.lost > 0 else { return nil }
            return LiveSample(t: ProcessInfo.processInfo.systemUptime, rssi: nil, noise: 0, tx: 0, ch: 0, band: "", bssid: nil, rtt: median(p.times), sent: p.times.count + p.lost, lost: p.lost)
        }
        return LiveSample(t: ProcessInfo.processInfo.systemUptime, rssi: w.rssiValue(), noise: w.noiseMeasurement(), tx: w.transmitRate(),
                          ch: c.channelNumber, band: b, bssid: w.bssid(), rtt: median(p.times), sent: p.times.count + p.lost, lost: p.lost)
    }

    /// macOS repeats old results for about 10 s after a scan ends, returning in
    /// milliseconds. Those belong to the previous spot, so they are refused.
    /// Measured with tools/scan-cadence.swift.
    let cooldown = 10.0
    let scanLasts = 11.0
    let hearsNeighbors = true
    private static let quickestRealScan = 1.0

    func scan() async -> [Network]? {
        await withCheckedContinuation { k in
            scanQueue.async { [self] in
                for _ in 0..<12 {
                    let a = Date()
                    let nets = (try? wifi?.scanForNetworks(withSSID: nil)) ?? []
                    if Date().timeIntervalSince(a) > Self.quickestRealScan, !nets.isEmpty {
                        return k.resume(returning: nets.compactMap { n in
                            guard let c = n.wlanChannel, let b = Self.band(c.channelBand) else { return nil }
                            return Network(ssid: n.ssid, bssid: n.bssid, ch: c.channelNumber, band: b, width: Self.width(c.channelWidth), rssi: n.rssiValue)
                        })
                    }
                    Thread.sleep(forTimeInterval: 1)
                }
                k.resume(returning: nil)
            }
        }
    }
}
