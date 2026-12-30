// Answers two questions about this Mac: how often does the live signal reading
// really change, and what does a scan return? Run: swift tools/wifi-bench.swift
import CoreWLAN
import Foundation

guard let i = CWWiFiClient.shared().interface() else { fatalError("no Wi-Fi") }
func name(_ b: CWChannelBand?) -> String {
    switch b { case .band2GHz: "2.4"; case .band5GHz: "5"; case .band6GHz: "6"; default: "?" }
}
print("link: ch \(i.wlanChannel()?.channelNumber ?? 0) band \(name(i.wlanChannel()?.channelBand)) rssi \(i.rssiValue()) noise \(i.noiseMeasurement()) tx \(i.transmitRate())")
var last = 0, lastT = Date(), gaps: [Double] = [], cost = 0.0
for _ in 0..<200 {
    let a = Date(); let r = i.rssiValue(); cost += Date().timeIntervalSince(a)
    if r != last { gaps.append(Date().timeIntervalSince(lastT)); last = r; lastT = Date() }
    usleep(50_000)
}
print("rssi changes in ~10s: \(gaps.count), gaps: \(gaps.map { String(format: "%.2f", $0) }), avg read \(cost / 200 * 1000) ms")
for n in 1...4 {
    let a = Date()
    do {
        let nets = try i.scanForNetworks(withSSID: nil)
        let dt = Date().timeIntervalSince(a)
        let by = Dictionary(grouping: nets) { name($0.wlanChannel?.channelBand) }.mapValues(\.count)
        print("scan \(n): \(String(format: "%.2f", dt))s \(nets.count) nets \(by) named:\(nets.filter { $0.ssid != nil }.count) noise≠0:\(nets.filter { $0.noiseMeasurement != 0 }.count) IE:\(nets.filter { $0.informationElementData != nil }.count)")
        print("   levels:", nets.map(\.rssiValue).sorted(by: >).prefix(12).map(String.init).joined(separator: " "))
    } catch { print("scan \(n) failed: \(error)") }
}
