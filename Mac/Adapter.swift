import AppKit
import CoreWLAN
import Foundation
import IOKit
import SurveyKit

/// Cuts what arrives into lines. Only the pipe's own queue touches it.
private final class Lines: @unchecked Sendable {
    private var rest = Data()
    func add(_ d: Data) -> [Data] {
        rest += d; var all = rest.split(separator: 10, omittingEmptySubsequences: false).map { Data($0) }
        rest = all.removeLast(); return all
    }
}

/// Listens through a USB Wi-Fi adapter. macOS has no drivers for these, so a small Linux machine in
/// OrbStack runs it, and Scanner/scanner.py inside that machine reports what it hears.
/// Everything here is optional: without an adapter nothing starts and nothing is shown.
@MainActor
final class Adapter: ObservableObject {
    enum Stage: Equatable {
        case absent, needsOrbStack, needsSetup, settingUp, starting, listening, off
        case failed(String)
    }
    @Published private(set) var stage = Stage.absent
    @Published private(set) var name = ""
    /// What the last sweep heard, and the bands this adapter has.
    @Published private(set) var networks = 0
    @Published private(set) var bands: [String] = []
    @Published var enabled = UserDefaults.standard.object(forKey: "usbAdapter") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "usbAdapter"); if !enabled { stop(); letGo() }; fails = 0; look() }
    }
    var onHeard: (([Heard]) -> Void)?
    /// The user's network names. Only devices on these are listened to.
    var names: () -> [String] = { [] }

    private struct Model { let vendor, product: Int, name, driver: String }
    /// From the drivers' own lists (modinfo mt76x2u, mt7921u), without Microsoft's Xbox controller receivers.
    private static let models = [
        Model(vendor: 0x0846, product: 0x9053, name: "Netgear A6210", driver: "mt76x2u"),
        Model(vendor: 0x0846, product: 0x9060, name: "Netgear A8000", driver: "mt7921u"),
        Model(vendor: 0x0846, product: 0x9065, name: "Netgear adapter", driver: "mt7921u"),
        Model(vendor: 0x35bc, product: 0x0107, name: "TP-Link adapter", driver: "mt7921u"),
        Model(vendor: 0x0e8d, product: 0x7961, name: "Wi-Fi 6E adapter", driver: "mt7921u"),
        Model(vendor: 0x0e8d, product: 0x7612, name: "Wi-Fi 5 adapter", driver: "mt76x2u"),
        Model(vendor: 0x3574, product: 0x6211, name: "Wi-Fi 6E adapter", driver: "mt7921u"),
        Model(vendor: 0x2357, product: 0x0137, name: "TP-Link adapter", driver: "mt76x2u"),
        Model(vendor: 0x0b05, product: 0x1833, name: "ASUS adapter", driver: "mt76x2u"),
        Model(vendor: 0x0b05, product: 0x17eb, name: "ASUS adapter", driver: "mt76x2u"),
        Model(vendor: 0x7392, product: 0xb711, name: "Edimax adapter", driver: "mt76x2u"),
    ]
    private static let machine = "wifimap-scanner", packages = ["iw", "wireless-regdb", "python3", "linux-firmware-mediatek"]
    private static let orb = ["/opt/homebrew/bin/orbctl", "/usr/local/bin/orbctl", "/Applications/OrbStack.app/Contents/MacOS/bin/orbctl"]
    private var tool: String? { Self.orb.first { FileManager.default.isExecutableFile(atPath: $0) } }

    private var process: Process?, input: Pipe?, fails = 0, retryAt = 0.0, busy = false, using: [String] = [], timer: Timer?
    /// Belongs to one start of the scanner, so a late line from an earlier one is ignored.
    private var run = 0
    /// Whether Linux was started since the app opened.
    private var used = false
    /// The adapter Linux has now. macOS may not list it meanwhile.
    private var held: Model?
    /// Giving it back takes a moment. A new start waits for that, or it would lose the adapter right after taking it.
    private var leaving: Task<Void, Never>?, missing: Double?
    /// What OrbStack calls the adapter while Linux has it.
    private var port: String?
    private var lastLine = 0.0, sweep = 0

    func begin() {
        guard timer == nil else { return }
        // Linux would otherwise keep running in the background after the app is closed.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.used, let tool = self.tool else { return }
                self.stop(); let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = ["stop", Self.machine]
                if let port = self.port, self.held != nil { p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", #""$0" usb detach "$1"; "$0" stop "$2""#, tool, port, Self.machine] }
                try? p.run()
            }
        }
        timer = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.look() } }
        look()
    }

    private func look() {
        guard !busy else { return }
        // While Linux has the adapter, macOS may not list it. The scanner itself says when it is unplugged.
        if process != nil {
            if using != names() { stop() }
            else if ProcessInfo.processInfo.systemUptime - lastLine > 60 { stop(); fail("The adapter went quiet."); return }
            else { return }
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let m = Self.plugged() ?? held else {
            // Going back from Linux to macOS also looks like being unplugged for a moment, and must not start it all over.
            if fails >= 3 { missing = missing ?? now; if leaving != nil || now - missing! < 5 { return } }
            missing = nil; set(.absent); fails = 0; return
        }
        missing = nil
        if name != m.name { name = m.name }
        guard enabled else { release(now); set(.off); return }
        guard let tool else { set(.needsOrbStack); return }
        if case .failed = stage {
            if fails >= 3 { release(now) }
            if fails >= 3 || now < retryAt { return }
        }
        busy = true
        Task { await start(m, tool); busy = false }
    }
    private func set(_ s: Stage) { if stage != s { stage = s } }

    private static func plugged() -> Model? {
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &found) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(found) }
        while case let d = IOIteratorNext(found), d != 0 {
            defer { IOObjectRelease(d) }
            func id(_ k: String) -> Int? { IORegistryEntryCreateCFProperty(d, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int }
            if let v = id("idVendor"), let p = id("idProduct"), let m = models.first(where: { $0.vendor == v && $0.product == p }) { return m }
        }
        return nil
    }

    // MARK: setting up

    /// Makes the Linux machine. OrbStack gives no USB devices to isolated ones, so `listen` hides the Mac's files instead.
    func setUp() {
        guard let tool, !busy else { return }
        busy = true; used = true; set(.settingUp)
        Task {
            var r = await Self.call(tool, ["start"], 90)
            if r.ok, await !Self.exists(tool) { r = await Self.call(tool, ["create", "alpine", Self.machine], 300) }
            if r.ok { r = await Self.call(tool, ["run", "-m", Self.machine, "-u", "root", "apk", "add", "-q"] + Self.packages, 300) }
            if r.ok { UserDefaults.standard.set(true, forKey: "usbAdapterReady"); fails = 0; set(.starting) } else { fail("Setup did not finish. \(r.text)", final: true) }
            busy = false; look()
        }
    }
    private static func exists(_ tool: String) async -> Bool { await call(tool, ["info", machine], 20).ok }

    // MARK: listening

    private func start(_ m: Model, _ tool: String) async {
        // Asked before OrbStack is opened: someone who never wanted this should not see it start.
        guard UserDefaults.standard.bool(forKey: "usbAdapterReady") else { set(.needsSetup); return }
        set(.starting); used = true; await leaving?.value
        let up = await Self.call(tool, ["start"], 90); guard up.ok else { fail("OrbStack did not start. \(up.text)"); return }
        guard await Self.exists(tool) else { UserDefaults.standard.set(false, forKey: "usbAdapterReady"); set(.needsSetup); return }
        // In another Linux machine the A6210 stopped responding while its firmware loaded, until the driver sent one block at a time.
        let load = "modprobe mt76_usb disable_usb_sg=1 && modprobe \(m.driver)"
        let ready = await Self.call(tool, ["run", "-m", Self.machine, "-u", "root", "sh", "-c", load], 60); guard ready.ok else { fail("The driver did not load. \(ready.text)"); return }
        // Already there when only the network names changed.
        if held == nil || fails > 0 {
            let hooked = await attach(m, tool); guard hooked.ok else { fail("Linux could not take the adapter. \(hooked.text)"); return }
            held = m
        }
        guard enabled else { letGo(); return }
        listen(tool)
    }

    private func attach(_ m: Model, _ tool: String) async -> (ok: Bool, text: String) {
        let list = await Self.call(tool, ["usb", "list", "-f", "json"], 20)
        guard list.ok, let id = Self.device(m, in: list.text) else { return (false, "OrbStack does not see it. Unplug it, wait 10 seconds and plug it in again.") }
        port = id; return await Self.call(tool, ["usb", "attach", id, "-m", Self.machine], 30)
    }
    /// Gives the adapter back to macOS.
    private func letGo() {
        guard let m = held, let tool else { return }
        held = nil
        leaving = Task {
            var r = await Self.call(tool, ["usb", "list", "-f", "json"], 20)
            if r.ok, let id = Self.device(m, in: r.text) { r = await Self.call(tool, ["usb", "detach", id], 20) }
            if !r.ok { held = m }   // Linux may still have it, and then only we know
            leaving = nil
        }
    }
    /// Tries again when giving it back failed.
    private func release(_ now: Double) { if held != nil, leaving == nil, now >= retryAt { retryAt = now + 30; letGo() } }
    private static func device(_ m: Model, in json: String) -> String? {
        let all = (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["devices"] as? [[String: Any]] ?? []
        func number(_ v: Any?) -> Int? { v as? Int ?? (v as? String).flatMap { Int($0.replacingOccurrences(of: "0x", with: ""), radix: 16) } }
        return all.first { number($0["vendor_id"]) == m.vendor && number($0["product_id"]) == m.product }.flatMap { $0["bus_id"] as? String }
    }

    /// The scanner reads whatever is in the air, so it runs without the Mac's folders in reach.
    private static let hide = #"for d in /mnt/mac /mnt/machines /Users /Volumes /private /Library /Applications; do umount -l "$d"; done; if grep -q "virtiofs mac" /proc/self/mountinfo; then echo '{"error":"the Mac folders could not be hidden from it"}'; exit 1; fi; exec "$@""#

    private func listen(_ tool: String) {
        guard let script = Bundle.main.url(forResource: "scanner", withExtension: "py").flatMap({ try? String(contentsOf: $0, encoding: .utf8) }) else { fail("The scanner is missing from the app.", final: true); return }
        using = names(); run += 1; lastLine = ProcessInfo.processInfo.systemUptime
        let mine = run, p = Process(), out = Pipe(), keep = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["run", "-m", Self.machine, "-u", "root", "unshare", "-m", "sh", "-c", Self.hide, "sh", "python3", "-u", "-c", script, CWWiFiClient.shared().interface()?.countryCode() ?? ""] + using
        p.standardOutput = out; p.standardInput = keep; p.standardError = FileHandle.nullDevice
        let lines = Lines()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let new = h.availableData, now = ProcessInfo.processInfo.systemUptime
            if new.isEmpty { h.readabilityHandler = nil; return }
            for line in lines.add(new) {
                guard let l = try? JSONDecoder().decode(ScannerLine.self, from: line) else { continue }
                Task { @MainActor in self?.take(l, at: now, run: mine) }
            }
        }
        p.terminationHandler = { [weak self] _ in Task { @MainActor in self?.ended(mine) } }
        do { try p.run(); process = p; input = keep } catch { fail("The scanner did not start. \(error.localizedDescription)") }
    }

    private func take(_ l: ScannerLine, at now: Double, run: Int) {
        guard run == self.run, process != nil else { return }
        lastLine = now
        if let e = l.error { stop(); if e == "unplugged" { held = nil; set(.absent) } else { fail("The adapter stopped: \(e).") }; return }
        if let b = l.bands { bands = b }
        if let n = l.nets { networks = n.count; fails = 0; set(.listening) }
        sweep += 1
        let h = l.heard(at: now, sweep: sweep); if !h.isEmpty { onHeard?(h) }
    }

    private func ended(_ run: Int) { if run == self.run, process != nil { stop(); fail("The adapter stopped responding.") } }
    private func stop() { run += 1; try? input?.fileHandleForWriting.close(); process?.terminate(); process = nil; input = nil; networks = 0 }
    private func fail(_ why: String, final: Bool = false) {
        fails = final ? 3 : fails + 1; retryAt = ProcessInfo.processInfo.systemUptime + 5
        if fails >= 3 { letGo() }   // so that macOS notices when it is plugged in again
        set(.failed(fails >= 3 ? why + " Unplug it, wait 10 seconds and plug it in again." : why + " Trying again."))
    }

    /// Runs a command off the main thread and gives up on it after `limit` seconds, whatever it is stuck on.
    private nonisolated static func call(_ tool: String, _ args: [String], _ limit: Double) async -> (ok: Bool, text: String) {
        await withCheckedContinuation { k in
            let once = Once(k), p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
            p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch { return once.answer(false, error.localizedDescription) }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
                guard !once.answered else { return }
                p.terminate(); once.answer(false, "It took too long.")
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
            }
            DispatchQueue.global().async {
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                p.waitUntilExit(); once.answer(p.terminationStatus == 0, text)
            }
        }
    }
}

/// Answers a waiting caller the first time only.
private final class Once: @unchecked Sendable {
    private let k: CheckedContinuation<(ok: Bool, text: String), Never>, lock = NSLock(); private var done = false
    init(_ k: CheckedContinuation<(ok: Bool, text: String), Never>) { self.k = k }
    var answered: Bool { lock.withLock { done } }
    func answer(_ ok: Bool, _ text: String) { if lock.withLock({ let first = !done; done = true; return first }) { k.resume(returning: (ok, text)) } }
}
