import Foundation
import Network
import SurveyKit
import UIKit

/// Waits for the Mac on loopback, which only the USB cable can reach, so
/// nothing on the Wi-Fi network can read the floor plan.
final class Link {
    var onMessage: ((MacMessage) -> Void)?
    var onChange: ((Bool) -> Void)?
    private var listener: NWListener?, peer: NWConnection?
    private var framer = Framer()

    func start() {
        guard listener == nil else { return }
        let p = NWParameters.tcp; p.allowLocalEndpointReuse = true
        (p.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options)?.noDelay = true
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: linkPort)!)
        guard let l = try? NWListener(using: p) else { return retry() }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] s in if case .failed = s { self?.retry() } }
        l.start(queue: .main); listener = l
    }
    /// iOS closes the listener when the app goes to the background.
    private func retry() { listener?.cancel(); listener = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.start() } }

    private func accept(_ c: NWConnection) {
        peer?.cancel(); peer = c; framer = Framer()
        c.stateUpdateHandler = { [weak self, weak c] s in
            guard let self, let c, c === self.peer else { return }
            switch s {
            case .ready: self.onChange?(true); self.read(c)
            case .failed, .cancelled: self.peer = nil; self.onChange?(false)
            default: break
            }
        }
        c.start(queue: .main)
    }
    private func read(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, end, err in
            guard let self, c === self.peer else { return }
            if let d { for m in self.framer.feed(d, as: MacMessage.self) { self.onMessage?(m) } }
            if end || err != nil { c.cancel() } else { self.read(c) }
        }
    }
    func send(_ m: PhoneMessage) {
        guard let peer, let d = try? Framer.frame(m) else { return }
        peer.send(content: d, completion: .contentProcessed { _ in })
    }
}
