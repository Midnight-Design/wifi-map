import Foundation

/// Pings the router ten times a second. No special rights are needed.
final class Pinger {
    private let fd: Int32
    private let lock = NSLock()
    private var out: [UInt16: Double] = [:]
    private var done: [Double] = []
    private var lost = 0
    private var seq: UInt16 = 0
    private var timer: DispatchSourceTimer?
    private var paused = false
    private let target: sockaddr_in
    private static let timeout = 1.0

    init?(router: String) {
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET)
        guard inet_pton(AF_INET, router, &a.sin_addr) == 1 else { return nil }
        target = a
        fd = Self.open()
        guard fd >= 0 else { return nil }
        let sock = fd
        Thread.detachNewThread { [weak self] in
            var b = [UInt8](repeating: 0, count: 1500)
            while true {
                let n = recv(sock, &b, b.count, 0), now = ProcessInfo.processInfo.systemUptime
                guard let self else { close(sock); return }
                guard n > 0 else {
                    // iOS kills sockets in the background. A new one takes over the same number.
                    if n == 0 || errno != EAGAIN {
                        Thread.sleep(forTimeInterval: 0.5)
                        let new = Self.open(); if new >= 0 { dup2(new, sock); close(new) }
                    }
                    continue
                }
                let h = Int(b[0] & 0x0F) * 4
                guard n >= h + 8, b[h] == 0 else { continue }
                let s = UInt16(b[h + 6]) << 8 | UInt16(b[h + 7])
                self.lock.withLock { if let t = self.out.removeValue(forKey: s) { self.done.append((now - t) * 1000) } }
            }
        }
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        t.schedule(deadline: .now(), repeating: 0.1, leeway: .milliseconds(5)); t.setEventHandler { [weak self] in self?.tick() }
        t.resume(); timer = t
    }
    deinit { timer?.cancel() }
    private static func open() -> Int32 {
        let f = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP); guard f >= 0 else { return f }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(f, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        return f
    }

    /// Scans pull the radio off its channel, which would look like lag in the house.
    func pause(_ p: Bool) { lock.withLock { paused = p; out = [:]; done = []; lost = 0 } }

    func take() -> (times: [Double], lost: Int) {
        lock.withLock { let r = (done, lost); done = []; lost = 0; return r }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        var p = [UInt8](repeating: 0, count: 32); p[0] = 8
        let go: Bool = lock.withLock {
            for (k, t) in out where now - t > Self.timeout { out[k] = nil; lost += 1 }
            guard !paused else { return false }
            seq &+= 1; out[seq] = now; p[6] = UInt8(seq >> 8); p[7] = UInt8(seq & 255); return true
        }
        guard go else { return }
        var sum: UInt32 = 0
        for i in stride(from: 0, to: p.count, by: 2) { sum += UInt32(p[i]) << 8 | UInt32(p[i + 1]) }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        let c = ~UInt16(sum); p[2] = UInt8(c >> 8); p[3] = UInt8(c & 255)
        var a = target
        withUnsafePointer(to: &a) { q in q.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = sendto(fd, p, p.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    }

    #if os(macOS)
    /// The router's address, from the routing table.
    static func router() -> String? {
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/sbin/route"); p.arguments = ["-n", "get", "default"]; p.standardOutput = o; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        let s = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return s.split(separator: "\n").first { $0.contains("gateway:") }?.split(separator: " ").last.map(String.init)
    }
    #endif
}
