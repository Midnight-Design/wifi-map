import Foundation
import SurveyKit

/// Saved houses and walks: plain JSON in Application Support.
struct Library {
    let root: URL
    init() {
        let base = ProcessInfo.processInfo.environment["WIFIMAP_DATA"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "WiFiMap")
        root = base
        try? FileManager.default.createDirectory(at: root.appending(path: "walks"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: root.appending(path: "houses"), withIntermediateDirectories: true)
    }
    private func decode<T: Decodable>(_ u: URL, _: T.Type) -> T? { (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private func write<T: Encodable>(_ v: T, _ u: URL) throws { try JSONEncoder().encode(v).write(to: u, options: .atomic) }

    /// Every house scan, newest first.
    func houses() -> [House] {
        let all = (try? FileManager.default.contentsOfDirectory(at: root.appending(path: "houses"), includingPropertiesForKeys: nil)) ?? []
        return all.compactMap { decode($0, House.self) }.sorted { $0.scanned > $1.scanned }
    }
    func house(_ id: UUID) -> House? { decode(houseFile(id), House.self) }
    private func houseFile(_ id: UUID) -> URL { root.appending(path: "houses/\(id).json") }
    private var openFile: URL { root.appending(path: "open.json") }
    /// The house scan that is open: the one chosen last, or else the newest.
    func house() -> House? { decode(openFile, [UUID].self)?.first.flatMap(house) ?? houses().first }
    func open(_ id: UUID) throws { try write([id], openFile) }
    func save(_ h: House) throws {
        try write(h, houseFile(h.id))
        // Sent on purpose, so it is wanted again.
        if isDeleted(h.id) { try write((decode(deletedFile, [UUID].self) ?? []).filter { $0 != h.id }, deletedFile) }
    }
    func isDeleted(_ id: UUID) -> Bool { decode(deletedFile, [UUID].self)?.contains(id) == true }
    /// Removes a house scan with its walks from this device.
    func delete(house id: UUID) throws {
        try write((decode(deletedFile, [UUID].self) ?? []) + [id], deletedFile)
        // The house goes last, so after an error it is still listed and can be deleted again.
        for s in (allWalks().filter { $0.house == id }) { try remove(file(s.id)) }
        if FileManager.default.fileExists(atPath: namesFile(id).path) { try remove(namesFile(id)) }
        try remove(houseFile(id))
    }
    private func remove(_ u: URL) throws {
        #if os(macOS)
        try FileManager.default.trashItem(at: u, resultingItemURL: nil)
        #else
        try FileManager.default.removeItem(at: u)
        #endif
    }
    private func allWalks() -> [Survey] {
        ((try? FileManager.default.contentsOfDirectory(at: root.appending(path: "walks"), includingPropertiesForKeys: nil)) ?? []).compactMap { decode($0, Survey.self) }
    }
    /// How many walks each house has.
    func walkCounts() -> [UUID: Int] { allWalks().reduce(into: [:]) { $0[$1.house, default: 0] += 1 } }
    func save(_ s: Survey) throws { try write(s, root.appending(path: "walks/\(s.id).json")) }
    func file(_ id: UUID) -> URL { root.appending(path: "walks/\(id).json") }
    private var deletedFile: URL { root.appending(path: "deleted.json") }
    /// Takes in a walk the other device recorded, which always has the latest version of it.
    /// Never brings back one that was deleted here. Returns whether anything changed.
    func merge(_ new: Survey) throws -> Bool {
        var s = new
        #if os(macOS)
        guard s.phone == true else { return false }
        #else
        guard s.phone != true else { return false }
        #endif
        if isDeleted(s.id) || isDeleted(s.house) { return false }
        // A name typed here stays.
        if let old = walk(s.id) { s.name = old.name; if s == old { return false } }
        try save(s); return true
    }
    func delete(_ id: UUID) throws {
        try write((decode(deletedFile, [UUID].self) ?? []) + [id], deletedFile)
        try remove(file(id))
    }
    /// For a walk whose house scan was cancelled: without a house it can never be shown.
    func discard(_ s: Survey) throws {
        do { try FileManager.default.removeItem(at: file(s.id)) } catch CocoaError.fileNoSuchFile {}
    }
    func lastWalk(house id: UUID, phone: Bool) -> Survey? {
        allWalks().filter { $0.house == id && ($0.phone == true) == phone }.max { $0.date < $1.date }
    }
    func walk(_ id: UUID) -> Survey? { decode(file(id), Survey.self) }
    func walks(of h: House) -> [Survey] {
        allWalks().filter { $0.house == h.id }.sorted { $0.date > $1.date }
    }
    /// Room names typed by the user. Kept apart from the house, which the phone sends again on every connection.
    private func namesFile(_ id: UUID) -> URL { root.appending(path: "names/\(id).json") }
    func names(_ id: UUID) -> [RoomLabel]? { decode(namesFile(id), [RoomLabel].self) }
    func save(names: [RoomLabel], house id: UUID) throws {
        try FileManager.default.createDirectory(at: root.appending(path: "names"), withIntermediateDirectories: true)
        try write(names, namesFile(id))
    }
    /// Names the user gave their own devices, by address.
    private var devicesFile: URL { root.appending(path: "names/devices.json") }
    private var devices: [String: String] { decode(devicesFile, [String: String].self) ?? [:] }
    func save(device: String, name: String) throws {
        try FileManager.default.createDirectory(at: root.appending(path: "names"), withIntermediateDirectories: true)
        var all = devices; all[device] = name.isEmpty ? nil : name; try write(all, devicesFile)
    }
    /// Names and dates of the saved files. Any save, rename or delete changes it, whoever made it.
    func stamp() -> String {
        "\(decode(openFile, [UUID].self) ?? []) " + ["houses", "walks", "names"].flatMap { d in ((try? FileManager.default.contentsOfDirectory(at: root.appending(path: d), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).map { u in
            "\(u.lastPathComponent) \((try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0)" } }.sorted().joined(separator: ",")
    }
    /// What the viewer shows. `draft` is a house still being scanned.
    func index(draft: House?, survey: Survey?) -> Data {
        struct Named: Encodable {
            var house: House, names: [RoomLabel]
            enum Key: CodingKey { case names }
            func encode(to e: Encoder) throws { try house.encode(to: e); var c = e.container(keyedBy: Key.self); try c.encode(names, forKey: .names) }
        }
        func named(_ h: House) -> Named { Named(house: h, names: decode(namesFile(h.id), [RoomLabel].self) ?? []) }
        struct Index: Encodable { var house: Named?; var surveys: [Survey]; var live = false; var devices: [String: String] }
        if let draft, let d = try? JSONEncoder().encode(Index(house: named(draft), surveys: survey.map { [$0] } ?? [], live: true, devices: devices)) { return d }
        let h = house()
        return (try? JSONEncoder().encode(Index(house: h.map(named), surveys: h.map(walks) ?? [], devices: devices))) ?? Data("{\"house\":null,\"surveys\":[]}".utf8)
    }
}
