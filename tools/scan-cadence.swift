// How soon after a scan will macOS do a real one instead of returning its cache?
// Run: swift tools/scan-cadence.swift
import CoreWLAN
import Foundation
let i = CWWiFiClient.shared().interface()!
let start = Date()
var old: [String: Int] = [:]
while Date().timeIntervalSince(start) < 75 {
    let a = Date()
    let nets = (try? i.scanForNetworks(withSSID: nil)) ?? []
    let now = Dictionary(nets.map { ("\($0.bssid ?? "nil")/\($0.wlanChannel?.channelNumber ?? 0)/\($0.ssid ?? "")", $0.rssiValue) }, uniquingKeysWith: max)
    let changed = now != old; old = now
    if changed { print(String(format: "t=%5.1f took %.2fs nets=%d withBSSID=%d CHANGED", a.timeIntervalSince(start), Date().timeIntervalSince(a), nets.count, nets.filter { $0.bssid != nil }.count)) }
    usleep(500_000)
}
let mine = i.wlanChannel()?.channelNumber ?? 0
print("own channel \(mine); widths:", Set(((try? i.scanForNetworks(withSSID: nil)) ?? []).compactMap { $0.wlanChannel?.channelWidth.rawValue }))
