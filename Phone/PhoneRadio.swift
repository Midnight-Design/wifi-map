import AppIntents
import Network
import SurveyKit
import UIKit

/// iOS gives apps no signal strength at all. Apple's Shortcuts app can read it, so a
/// shortcut the user makes passes each reading in through `RecordReading`.
final class PhoneRadio: Ears {
    @MainActor static let shared = PhoneRadio()
    let network: String? = nil, accessPoint: String? = nil
    /// Kept up to date by `RouterWatch`.
    var onWiFi = true
    let scanLasts = 0.0, cooldown = 0.0, hearsNeighbors = false
    /// The band the user says they are walking. It settles channel numbers that two bands share.
    var wanted: String?
    /// Set when a reading arrived whose band cannot be told from its channel.
    private(set) var unclear = false
    private(set) var last: (t: Double, rssi: Int)?
    private var fresh: LiveSample?, busyUntil = 0.0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var live: Bool { last.map { now - $0.t < 5 } ?? false }
    /// The switch on the first screen.
    static var enabled: Bool { UserDefaults.standard.object(forKey: "signalOn") as? Bool ?? true }
    /// Whether the app may start the shortcut by itself. A shortcut the user started from Shortcuts
    /// earns one try, because one made without its first step would leave them in the Shortcuts app.
    enum AutoStart: Int { case unknown, worthTrying, tried, works }
    static var autoStart: AutoStart {
        get { AutoStart(rawValue: UserDefaults.standard.integer(forKey: "autoStart")) ?? .unknown }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "autoStart") }
    }
    private var startedAt = 0.0, calledHere = 0.0, awaySince: Double?, stuckAway = false
    func beforeStart() { startedAt = now; awaySince = nil; stuckAway = false }
    /// How the last start by this app went. Nil until the shortcut has called for a few seconds. Only calls
    /// while this app is in front show that it came back.
    var verdict: AutoStart? { stuckAway ? .tried : calledHere > startedAt + 3 ? .works : nil }
    /// The shortcut is running, with or without a reading. If it keeps calling while another app is in
    /// front, it did not bring this one back first. A single call can still come in the middle of a good switch.
    @MainActor func call() {
        if Self.autoStart == .unknown { Self.autoStart = .worthTrying }
        guard UIApplication.shared.applicationState == .background else { awaySince = nil; calledHere = now; return }
        if let a = awaySince { if now - a > 3, a - startedAt < 10 { stuckAway = true } } else { awaySince = now }
    }
    /// When the shortcut was last told to stop.
    private var told: Double?

    /// Models before the iPhone 15 Pro, and the 16e, have no 6 GHz radio.
    static let hasSix: Bool = {
        var u = utsname(); uname(&u)
        let id = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard id.hasPrefix("iPhone"), let major = Int(id.dropFirst(6).prefix { $0.isNumber }) else { return true }
        return major >= 16 && id != "iPhone17,5"
    }()

    func hear(rssi: Int, channel: Int?, bssid: String?) {
        guard (-120 ... -1).contains(rssi) else { return }
        last = (now, rssi); told = nil
        unclear = Self.hasSix && wanted == nil && channel.map(Channel.unclear) == true
        guard let c = channel, !unclear, let b = Channel.band(c, six: Self.hasSix && wanted == "6") else { return }
        fresh = LiveSample(t: now, rssi: rssi, noise: 0, tx: 0, ch: c, band: b, bssid: bssid, rtt: nil, sent: 0, lost: 0)
    }

    func read(_ p: (times: [Double], lost: Int)) -> LiveSample? {
        if !Self.enabled { fresh = nil }
        guard fresh != nil || !p.times.isEmpty || p.lost > 0 else { return nil }
        var s = fresh ?? LiveSample(t: now, rssi: nil, noise: 0, tx: 0, ch: 0, band: "", bssid: nil, rtt: nil, sent: 0, lost: 0)
        fresh = nil; s.rtt = median(p.times); s.sent = p.times.count + p.lost; s.lost = p.lost
        return s
    }
    func scan() async -> [SurveyKit.Network]? { [] }

    /// Lets the shortcut's loop end by itself some time after the walk does.
    func keepAlive(_ s: Double = 120) { busyUntil = max(busyUntil, now + s) }
    var listening: Bool { if busyUntil == 0 { keepAlive() }; return Self.enabled && now < busyUntil }
    /// Runs the shortcut by name. Its first step comes straight back here.
    static let start = URL(string: "shortcuts://run-shortcut?name=WiFi%20Map%20signal")!
    /// Our shortcut ends itself when told to stop. One made by hand may not, and only an error ends that.
    func ignoresStop() -> Bool {
        last = nil   // it is ending, so the next walk must start it again
        if let t = told, now - t < 60 { return now - t > 4 }
        told = now; return false
    }
}

struct RecordReading: AppIntent {
    static let title: LocalizedStringResource = "Record Wi-Fi Reading"
    static let description = IntentDescription("Passes a signal reading from Get Network Details to the walk in progress.")
    static let openAppWhenRun = false
    // Text, because Shortcuts hands these over as numbers or as text depending on how they were picked.
    @Parameter(title: "RSSI") var rssi: String
    @Parameter(title: "Channel Number") var channel: String?
    @Parameter(title: "BSSID") var bssid: String?
    static var parameterSummary: some ParameterSummary { Summary("Record \(\.$rssi) on channel \(\.$channel) from \(\.$bssid)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard PhoneRadio.shared.listening else {
            if PhoneRadio.shared.ignoresStop() { throw Stopped.noWalk }
            return .result(value: "stop")
        }
        PhoneRadio.shared.call()
        // Off Wi-Fi there is nothing to read. An error here would end the shortcut's loop.
        if rssi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .result(value: "go") }
        guard let r = Channel.number(rssi) else { throw Stopped.notANumber }
        PhoneRadio.shared.hear(rssi: r, channel: channel.flatMap(Channel.number), bssid: bssid.flatMap(Channel.address))
        return .result(value: "go")
    }
    enum Stopped: Error, CustomLocalizedStringResourceConvertible {
        case noWalk, notANumber
        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .noWalk: "No walk is running, so the signal shortcut stopped."
            case .notANumber: "RSSI was not a number. In the shortcut, set the first Get Network Details to RSSI."
            }
        }
    }
}

/// Stands in for the cable when the phone records by itself.
final class Loop: PhoneLink {
    var onMessage: ((PhoneMessage, Double) -> Void)?
    var onChange: ((Bool) -> Void)?
    var onReply: ((MacMessage) -> Void)?
    func start() {}
    func send(_ m: MacMessage) { DispatchQueue.main.async { [weak self] in self?.onReply?(m) } }
    func deliver(_ m: PhoneMessage) { onMessage?(m, ProcessInfo.processInfo.systemUptime) }
}

/// The default route from the kernel. iOS often leaves `NWPath.gateways` empty, and its
/// SDK leaves out the header for this, so the layout (BSD `rt_msghdr`) is written out here.
enum RouteTable {
    static func router(of name: String) -> String? {
        let index = if_nametoindex(name); guard index > 0 else { return nil }
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, 2 /* NET_RT_FLAGS */, 2 /* RTF_GATEWAY */], size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var b = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &b, &size, nil, 0) == 0 else { return nil }
        let header = 92
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        var at = 0
        while at + header + 8 <= size {
            let length = u16(at); guard length > header, at + length <= size else { return nil }
            defer { at += length }
            // Destination first, then gateway, each padded to four bytes.
            let to = at + header, via = to + max(4, (Int(b[to]) + 3) & ~3)
            guard u16(at + 4) == index, b[at + 12] & 3 == 3, via + 8 <= at + length, b[via + 1] == UInt8(AF_INET) else { continue }
            let anywhere = b[to] < 8 || b[(to + 4)..<(to + 8)].allSatisfy { $0 == 0 }
            if anywhere { return b[(via + 4)..<(via + 8)].map { "\($0)" }.joined(separator: ".") }
        }
        return nil
    }
}

/// Finds the router whenever the phone joins or changes Wi-Fi.
final class RouterWatch {
    private var monitor: NWPathMonitor?, current: String?
    func start(_ found: @escaping (String) -> Void) {
        guard monitor == nil else { return }
        let m = NWPathMonitor(requiredInterfaceType: .wifi); monitor = m
        m.pathUpdateHandler = { [weak self] p in
            let r = p.status == .satisfied ? p.gateways.lazy.compactMap { g -> String? in
                guard case let .hostPort(.ipv4(a), _) = g else { return nil }
                return a.rawValue.map(String.init).joined(separator: ".")
            }.first ?? p.availableInterfaces.lazy.compactMap { RouteTable.router(of: $0.name) }.first : nil
            if let self, self.monitor != nil { MainActor.assumeIsolated { PhoneRadio.shared.onWiFi = p.status == .satisfied } }
            // Losing Wi-Fi keeps the old router, so the outage is recorded as dropouts.
            guard let self, self.monitor != nil, let r, r != self.current else { return }
            self.current = r; found(r)
        }
        m.start(queue: .main)
    }
    func stop() { monitor?.cancel(); monitor = nil; current = nil }
}
