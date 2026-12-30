import Foundation

enum SpeedSource: String, CaseIterable, Identifiable {
    #if os(macOS)
    case off, internet, iperf
    #else
    case off, internet
    #endif
    var id: String { rawValue }
    /// Seconds a test usually takes.
    var lasts: Double { self == .off ? 0 : self == .internet ? 3 : 4.3 }
    var label: String { 
        switch self {
        case .off: "Off"
        case .internet: "Internet (Cloudflare)"
        #if os(macOS)
        case .iperf: "Home server (iperf3)"
        #endif
        }
    }
}

enum SpeedTest {
    /// Megabits per second, or nil if the test could not run.
    static func run(_ s: SpeedSource, server: String) async -> Double? {
        switch s {
        case .off: nil
        case .internet: await internet()
        #if os(macOS)
        case .iperf: await iperf(server)
        #endif
        }
    }

    private static func internet() async -> Double? {
        let c = URLSessionConfiguration.ephemeral; c.requestCachePolicy = .reloadIgnoringLocalCacheData; c.timeoutIntervalForRequest = 5; c.allowsCellularAccess = false
        let meter = Meter(), session = URLSession(configuration: c, delegate: meter, delegateQueue: nil)
        for _ in 0..<4 { session.dataTask(with: URL(string: "https://speed.cloudflare.com/__down?bytes=25000000")!).resume() }
        try? await Task.sleep(for: .seconds(3))
        session.invalidateAndCancel()
        return meter.result
    }

    private final class Meter: NSObject, URLSessionDataDelegate {
        private let lock = NSLock(); private var first: Double?, last = 0.0, bytes = 0, skipped = false
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler((response as? HTTPURLResponse)?.statusCode == 200 ? .allow : .cancel)
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.withLock {
                let now = ProcessInfo.processInfo.systemUptime
                guard let f = first else { first = now; return }
                // Skip the ramp-up, which says more about distance than about Wi-Fi.
                if now - f < 0.3 { return }
                if !skipped { skipped = true; first = now - 0.3; start = now; return }
                bytes += data.count; last = now
            }
        }
        private var start = 0.0
        var result: Double? { lock.withLock { bytes > 200_000 && last - start > 0.05 ? Double(bytes) * 8 / (last - start) / 1e6 : nil } }
    }

    #if os(macOS)
    private static func iperf(_ server: String) async -> Double? {
        guard let exe = ["/opt/homebrew/bin/iperf3", "/usr/local/bin/iperf3"].first(where: FileManager.default.isExecutableFile), !server.isEmpty, !server.hasPrefix("-") else { return nil }
        return await Task.detached {
            let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = ["-c", server, "-R", "-J", "-t", "3", "-O", "1", "-P", "4", "--connect-timeout", "2000"]; p.standardOutput = o; p.standardError = Pipe()
            guard (try? p.run()) != nil else { return nil }
            let d = o.fileHandleForReading.readDataToEndOfFile()
            let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
            let r = ((j?["end"] as? [String: Any])?["sum_received"] as? [String: Any])?["bits_per_second"] as? Double
            return r.map { $0 / 1e6 }
        }.value
    }
    #endif
}
