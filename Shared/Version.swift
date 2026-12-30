import Foundation

/// Which build this is, such as "Version 1.0 (20261230.005142), 15b5180 + changes". `tools/version.sh` supplies the parts.
enum Version {
    static let text: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        func value(_ key: String) -> String { info[key] as? String ?? "" }
        let commit = value("BuildCommit")
        return "Version \(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))" + (commit.isEmpty ? ", unknown commit" : ", \(commit)")
    }()
}
