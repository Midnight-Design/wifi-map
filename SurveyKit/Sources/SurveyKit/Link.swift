import Foundation

/// The phone listens here on loopback only; the Mac reaches it through the USB cable.
public let linkPort: UInt16 = 47801

public enum PhoneMessage: Codable, Sendable {
    case hello(device: String)
    /// Whether the phone is in the middle of recording without the Mac.
    case alone(Bool)
    case pong(id: Int, phone: Double)
    /// The house open on the phone.
    case house(House)
    /// Another house saved on the phone. The Mac keeps a copy but goes on showing the open one.
    case saved(House)
    case poses([Pose])
    case accessPoint(AccessPoint)
    case command(Command)
    /// Record a walk while the house is still being scanned. The house follows later under this id.
    /// `session` names this one recording.
    case startTogether(house: UUID, session: UUID)
    /// Throw away everything recorded since this phone time, because that room is being redone.
    /// `lost` when the phone lost its place, not when the user chose to redo a room.
    case discard(since: Double, session: UUID, lost: Bool? = nil)
    /// The house so far, for the live view. Nil when the scan is abandoned.
    case draft(House?)
    /// End or cancel this one recording, and no other. Repeated until the state shows it is over.
    case finish(session: UUID, cancel: Bool)
    /// A walk the phone recorded without the Mac.
    case walk(Survey)
}

public enum Command: String, Codable, Sendable { case startWalk, endWalk, scanHere, cancelWalk, pause, resume }

public enum MacMessage: Codable, Sendable {
    /// Ask for everything after this pose number, so a pulled cable loses nothing.
    case resume(after: Int)
    case ping(id: Int)
    case state(WalkState)
    /// Where all-band scans were taken.
    case spots([[Float]])
    case orb(p: [Float], rssi: Int, rtt: Double?)
    /// A finished walk, so the phone can show it too.
    case walk(Survey)
    /// Room names typed on the Mac.
    case names(house: UUID, [RoomLabel])
}

/// Something that cost data. Shown for a few seconds.
public struct Trouble: Codable, Equatable, Sendable {
    /// New each time, so the same trouble twice is noticed twice.
    public var id = UUID()
    public var title: String, help: String
    public init(_ title: String, _ help: String) { self.title = title; self.help = help }
    /// What an older app shows as its note.
    public var words: String { "\(title) \(help)" }
}

public struct WalkState: Codable, Equatable, Sendable {
    public var walking = false
    /// Non-nil while the user must hold still.
    public var holdStill: String?
    public var paused = false
    /// Rough seconds left to hold still.
    public var holdLeft = 0
    /// Where the scan is. Optional, like everything added later, because an older app does not send it.
    public var step: ScanStep?
    public var scanned: ScanResult?
    /// When the running or last scan began, on the phone's clock.
    public var scanFrom: Double?
    /// Recording time, not counting pauses.
    public var seconds = 0
    public var rssi: Int?
    public var band: String?
    public var rtt: Double?
    /// Readings so far on each band.
    public var counts: [String: Int] = [:]
    /// The band the user set out to walk, and how often the device changed band or access point.
    public var wanted: String?
    public var switches = 0
    public var samples = 0
    public var stops = 0
    /// Seconds until macOS will perform another real scan.
    public var scanReadyIn = 0
    public var note: String?
    /// The note, unless it only repeats the warning. That is drawn on its own, so nothing moves when it fades.
    public var remark: String? { note == trouble?.words ? nil : note }
    /// A scan that was missed, or a walk that recorded nothing. Fields added here must be optional: the two apps can be different versions.
    public var trouble: Trouble?
    /// The last save failed, and it is still being tried.
    public var unsaved: Bool?
    /// The recording device has been off Wi-Fi for a few seconds.
    public var offline: Bool?
    /// The recording in progress, so the phone never takes another walk for its own.
    public var session: UUID?
    /// The house this recording belongs to, or the one the next walk would.
    public var house: UUID?
    /// The session whose request this state answers, so the phone cannot mistake a routine update for a reply.
    public var answering: UUID?
    public init() {}
}

/// Newline-delimited JSON. JSONEncoder never emits a raw newline, so it is a safe delimiter.
public struct Framer {
    private var buffer = Data()
    public init() {}
    public static func frame<T: Encodable>(_ value: T) throws -> Data {
        var d = try JSONEncoder().encode(value); d.append(0x0A); return d
    }
    public mutating func feed<T: Decodable>(_ data: Data, as: T.Type) -> [T] {
        buffer.append(data)
        var out: [T] = []
        while let i = buffer.firstIndex(of: 0x0A) {
            if let v = try? JSONDecoder().decode(T.self, from: buffer[buffer.startIndex..<i]) { out.append(v) }
            buffer = Data(buffer[buffer.index(after: i)...])
        }
        return out
    }
}
