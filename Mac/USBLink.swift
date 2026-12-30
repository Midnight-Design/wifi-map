import Foundation
import SurveyKit

/// Talks to the phone over the charging cable. macOS already runs a service
/// (usbmuxd) that forwards a connection to a port on a plugged-in iPhone.
final class USBLink: PhoneLink {
    var onMessage: ((PhoneMessage, Double) -> Void)?
    var onChange: ((Bool) -> Void)?
    private let queue = DispatchQueue(label: "usb")
    private let writes = DispatchQueue(label: "usb.write")
    private var fd: Int32 = -1
    private let lock = NSLock()

    func start() { queue.async { [weak self] in while let self { self.session(); Thread.sleep(forTimeInterval: 1.5) } } }

    func send(_ m: MacMessage) {
        guard let d = try? Framer.frame(m) else { return }
        writes.async { [self] in
            lock.lock(); let f = fd; lock.unlock()
            if f >= 0 { _ = Self.writeAll(f, d) }
        }
    }

    private func session() {
        guard let f = Self.local() ?? Self.devices().lazy.compactMap({ Self.open(device: $0, port: linkPort) }).first else { return }
        lock.lock(); fd = f; lock.unlock()
        onChange?(true)
        var framer = Framer(), buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(f, &buf, buf.count)
            guard n > 0 else { break }
            let at = ProcessInfo.processInfo.systemUptime
            for m in framer.feed(Data(buf[0..<n]), as: PhoneMessage.self) { onMessage?(m, at) }
        }
        // Waits for queued writes so the descriptor is never reused under them.
        writes.sync { lock.lock(); fd = -1; lock.unlock(); close(f) }
        onChange?(false)
    }

    /// The simulator and tools/fake-phone.py listen on this Mac. Off unless asked for.
    private static func local() -> Int32? {
        guard ProcessInfo.processInfo.environment["WIFIMAP_LOCAL"] != nil else { return nil }
        let f = socket(AF_INET, SOCK_STREAM, 0); var one: Int32 = 1; setsockopt(f, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = linkPort.bigEndian; a.sin_addr.s_addr = UInt32(0x7F000001).bigEndian
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(f, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { close(f); return nil }
        return f
    }

    // MARK: usbmuxd

    private static func socketToMux() -> Int32? {
        let f = socket(AF_UNIX, SOCK_STREAM, 0); guard f >= 0 else { return nil }
        var one: Int32 = 1; setsockopt(f, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array("/var/run/usbmuxd".utf8)) }
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(f, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0 else { close(f); return nil }
        return f
    }

    private static func request(_ f: Int32, _ body: [String: Any]) -> [String: Any]? {
        var b = body; b["ProgName"] = "WiFiMap"; b["ClientVersionString"] = "1"; b["kLibUSBMuxVersion"] = 3
        guard let xml = try? PropertyListSerialization.data(fromPropertyList: b, format: .xml, options: 0) else { return nil }
        var d = Data()
        for v in [UInt32(16 + xml.count), 1, 8, 1] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        guard writeAll(f, d + xml), let head = readExactly(f, 16) else { return nil }
        let len = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard len > 16, len < 1 << 20, let r = readExactly(f, len - 16) else { return nil }
        return try? PropertyListSerialization.propertyList(from: r, format: nil) as? [String: Any]
    }

    /// Every device on a cable. An iPad may be listed before the phone that runs the app.
    private static func devices() -> [Int] {
        guard let f = socketToMux() else { return [] }; defer { close(f) }
        let list = request(f, ["MessageType": "ListDevices"])?["DeviceList"] as? [[String: Any]] ?? []
        return list.filter { ($0["Properties"] as? [String: Any])?["ConnectionType"] as? String == "USB" }.compactMap { $0["DeviceID"] as? Int }
    }

    private static func open(device: Int, port: UInt16) -> Int32? {
        guard let f = socketToMux() else { return nil }
        let r = request(f, ["MessageType": "Connect", "DeviceID": device, "PortNumber": Int(port.bigEndian)])
        guard r?["Number"] as? Int == 0 else { close(f); return nil }
        return f
    }

    private static func writeAll(_ f: Int32, _ d: Data) -> Bool {
        d.withUnsafeBytes { p in
            var done = 0
            while done < p.count { let n = write(f, p.baseAddress! + done, p.count - done); if n <= 0 { return false }; done += n }
            return true
        }
    }
    private static func readExactly(_ f: Int32, _ n: Int) -> Data? {
        var out = Data(), buf = [UInt8](repeating: 0, count: n)
        while out.count < n { let r = read(f, &buf, n - out.count); if r <= 0 { return nil }; out.append(contentsOf: buf[0..<r]) }
        return out
    }
}
