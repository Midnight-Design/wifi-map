import Foundation

/// The part of a scan that is running, as the recorder describes it to whoever draws it.
public struct ScanStep: Codable, Equatable, Sendable {
    /// The scan this step belongs to.
    public var id = UUID()
    /// Which stretch of the ring this step fills.
    public var from: Double, to: Double
    /// How long it usually takes, and how long it has run.
    public var seconds: Double, spent = 0.0

    /// Short of a full ring, because only a saved scan may close it.
    public static let brim = 0.95
    public static func plan(_ seconds: [Double]) -> [ScanStep] {
        let id = UUID(), all = max(seconds.reduce(0, +), 0.001); var done = 0.0
        return seconds.map { s in defer { done += s }; return ScanStep(id: id, from: done / all * brim, to: (done + s) / all * brim, seconds: s) }
    }
    /// Steady at first, then ever slower, so a step that runs long never claims to be finished.
    func fill(_ t: Double) -> Double {
        let x = max(0, t) / max(seconds, 0.001), knee = 0.6
        return from + (to - from) * (x < knee ? x : 1 - (1 - knee) * exp(-(x - knee) / (1 - knee)))
    }
}

/// How the last scan ended. A scan that was called off has no result.
public struct ScanResult: Codable, Equatable, Sendable {
    public var id: UUID, saved: Bool
    public init(id: UUID, saved: Bool) { self.id = id; self.saved = saved }
}

/// Turns the states a recorder sends into a ring that only moves forward and closes only for a saved scan.
public struct ScanRing: Equatable, Sendable {
    public enum Phase: Sendable { case idle, filling, saved, failed }
    public private(set) var phase = Phase.idle
    /// When the scan ended.
    public private(set) var ended = 0.0
    private var step = ScanStep(from: 0, to: 0, seconds: 1), began = 0.0
    /// How far the ring was from the new step when it changed. It catches up instead of jumping.
    private var lag = 0.0, changed = 0.0
    /// An older Mac names neither its steps nor its results, so there the number of stops tells.
    private var stops = 0, named = false
    public init() {}

    public mutating func follow(_ s: WalkState, now: Double) {
        if s.holdStill != nil {
            let fresh = phase != .filling || (named && s.step != nil && s.step?.id != step.id)
            // A Mac from before steps were sent only counts down.
            guard let n = s.step ?? (fresh ? ScanStep(from: 0, to: ScanStep.brim, seconds: Double(max(1, s.holdLeft))) : nil) else { return }
            guard fresh || n.from != step.from || n.to != step.to else { return }
            let was = fresh ? n.fill(n.spent) : fill(now)
            if fresh { stops = s.stops; named = s.step != nil }
            phase = .filling; step = n; began = now - n.spent; changed = now; lag = n.fill(n.spent) - was
        } else if phase == .filling {
            let end: Phase = !s.walking ? .idle
                : named ? s.scanned?.id != step.id ? .idle : s.scanned!.saved ? .saved : .failed
                : s.stops < stops ? .idle : s.stops > stops ? .saved : .failed
            step = ScanStep(id: step.id, from: fill(now), to: 1, seconds: 1); ended = now; phase = end
        } else if phase == .saved, named, s.scanned?.id != step.id {
            phase = .idle   // the room was thrown away right after the scan
        }
    }
    public mutating func clear() { phase = .idle }

    public static let closing = 0.3
    /// From 0 to 1, and 1 only once the scan is saved.
    public func fill(_ now: Double) -> Double {
        switch phase {
        case .idle: return 0
        case .filling: return min(ScanStep.brim, max(0, step.fill(now - began) - lag * exp(-(now - changed) / 0.3)))
        case .failed: return step.from
        case .saved: let x = min(1, max(0, (now - ended) / Self.closing)); return step.from + (1 - step.from) * (1 - pow(1 - x, 3))
        }
    }
}
