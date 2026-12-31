import Foundation

enum SpeedSource: String, CaseIterable, Identifiable {
    #if os(macOS)
    case off, internet, iperf
    #else
    case off, internet
    #endif
    var id: String { rawValue }
    /// Seconds a test usually takes.
    var lasts: Double { self == .off ? 0 : self == .internet ? 2 : 4.3 }
    var label: String { 
        switch self {
        case .off: "Off"
        case .internet: "Internet (Apple)"
        #if os(macOS)
        case .iperf: "Home server (iperf3)"
        #endif
        }
    }
}

enum SpeedTest {
    /// Megabits per second. Without them, `refused` says that the server had too many requests, so waiting helps.
    struct Outcome { var mbps: Double?, refused = false }
    static func run(_ s: SpeedSource, server: String) async -> Outcome {
        switch s {
        case .off: Outcome()
        case .internet: await internet()
        #if os(macOS)
        case .iperf: Outcome(mbps: await iperf(server))
        #endif
        }
    }

    /// The server behind the speed test in macOS (`networkQuality`). Cloudflare's stops answering after about eight tests,
    /// which is a quarter of a house.
    private static let source = URL(string: "https://mensura.cdn-apple.com/api/v1/gm/large")!

    private static func internet() async -> Outcome {
        let c = URLSessionConfiguration.ephemeral; c.requestCachePolicy = .reloadIgnoringLocalCacheData; c.timeoutIntervalForRequest = 5; c.allowsCellularAccess = false
        let meter = Meter(), session = URLSession(configuration: c, delegate: meter, delegateQueue: nil), began = ProcessInfo.processInfo.systemUptime
        for _ in 0..<4 { session.dataTask(with: source).resume() }
        // The file is endless for this purpose, so the test ends by the clock. A longer one costs data at every stop and says the same.
        while !Task.isCancelled, !meter.done, ProcessInfo.processInfo.systemUptime - began < 4 { try? await Task.sleep(for: .seconds(0.05)) }
        let outcome = meter.outcome; session.invalidateAndCancel()
        return outcome
    }

    private final class Meter: NSObject, URLSessionDataDelegate {
        private let lock = NSLock(); private var first: Double?, start: Double?, bytes = 0, refused = 0, ended = 0
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let code = (response as? HTTPURLResponse)?.statusCode, good = code == 200; if code == 429 || code == 503 { lock.withLock { refused += 1 } }
            completionHandler(good ? .allow : .cancel)
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.withLock {
                let now = ProcessInfo.processInfo.systemUptime
                guard let first else { first = now; return }
                // Skip the ramp-up, which says more about distance than about Wi-Fi.
                guard now - first >= 0.4 else { return }
                guard start != nil else { start = now; return }
                bytes += data.count
            }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { lock.withLock { ended += 1 } }
        private var took: Double { start.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0 }
        private var plenty: Bool { bytes > 60_000_000 }
        /// Steady enough, or every download has ended, which this file only does when something went wrong. Slow Wi-Fi gets more time.
        var done: Bool { lock.withLock { ended == 4 || plenty || took >= 1.2 && bytes > 200_000 } }
        /// The time runs until now, not until the last data, so a download that froze does not count as fast.
        var outcome: Outcome {
            lock.withLock {
                let good = ended < 4 && (plenty || took >= 0.3 && bytes > 20_000)
                return Outcome(mbps: good ? Double(bytes) * 8 / took / 1e6 : nil, refused: !good && refused > 0)
            }
        }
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
