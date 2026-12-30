import Foundation

/// iOS reports a channel number without its band, and 6 GHz reuses numbers from the other two.
public enum Channel {
    /// Numbers that exist both in 6 GHz and in a lower band.
    public static func unclear(_ n: Int) -> Bool { [1, 5, 9, 13].contains(n) || (149...177).contains(n) && n % 4 == 1 }
    /// `six` settles the unclear ones.
    public static func band(_ n: Int, six: Bool) -> String? {
        if unclear(n), six { return "6" }
        if (1...14).contains(n) { return "2.4" }
        if (36...144).contains(n), n % 4 == 0 { return "5" }
        if (149...177).contains(n), n % 4 == 1 { return "5" }
        return (1...233).contains(n) && n % 4 == 1 ? "6" : nil
    }
    /// iOS drops leading zeros from an address and macOS keeps them.
    public static func address(_ s: String) -> String? {
        let p = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().split(separator: ":")
        guard p.count == 6, p.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        return p.map { $0.count == 1 ? "0\($0)" : String($0) }.joined(separator: ":")
    }
    /// The first whole number in some text, such as "-52 dBm".
    public static func number(_ s: String) -> Int? {
        let t = s.replacing("\u{2212}", with: "-")
        guard let i = t.firstIndex(where: { $0.isASCII && $0.isNumber }) else { return nil }
        guard let n = Int(t[i...].prefix { $0.isASCII && $0.isNumber }) else { return nil }
        return i > t.startIndex && t[t.index(before: i)] == "-" ? -n : n
    }
}
