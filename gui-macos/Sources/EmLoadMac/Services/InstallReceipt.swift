import Foundation

/// The release channel EmLoader recorded at install time. Updates are only
/// offered from this channel so a Stable install is not pushed Canary builds
/// (and vice versa).
enum AppTier: String, CaseIterable {
    case stable
    case beta
    case canary

    var displayName: String {
        switch self {
        case .stable: return "Stable"
        case .beta:   return "Beta"
        case .canary: return "Canary"
        }
    }

    /// Prefer the explicit `tier` in the install receipt. Older receipts only
    /// carry the `EmLoadRelease` stamp, which still identifies the channel.
    init(tier: String?, release: String?) {
        let explicit = tier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch explicit {
        case "canary": self = .canary
        case "beta":   self = .beta
        case "stable": self = .stable
        default:
            let stamp = release?.lowercased() ?? ""
            if stamp.contains("canary") {
                self = .canary
            } else if stamp.contains("beta") {
                self = .beta
            } else {
                self = .stable
            }
        }
    }

    /// Whether a GitHub release version belongs to this channel. Release
    /// candidates and preview builds track Stable; `canarybeta1` is Canary.
    func matches(_ version: ReleaseVersion) -> Bool {
        let kind = version.prereleaseKind?.lowercased() ?? ""
        switch self {
        case .stable: return !kind.contains("beta") && !kind.contains("canary")
        case .beta:   return kind.contains("beta") && !kind.contains("canary")
        case .canary: return kind.contains("canary")
        }
    }
}

struct InstallReceiptInfo {
    let version: String?
    let release: String?
    let tier: AppTier
}

/// Reads the receipt written by EmLoader at
/// `/Library/Application Support/EmLoad/install-receipt.json`.
enum InstallReceipt {

    static func fileURL(defaults: FileManager = .default) -> URL {
        if let override = ProcessInfo.processInfo.environment["EMLOAD_RECEIPT"],
           !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let system = URL(fileURLWithPath: "/Library/Application Support/EmLoad")
            .appendingPathComponent("install-receipt.json")
        if defaults.fileExists(atPath: system.path) { return system }
        let user = defaults.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EmLoad/install-receipt.json")
        return defaults.fileExists(atPath: user.path) ? user : system
    }

    static func load(defaults: FileManager = .default) -> InstallReceiptInfo {
        let url = fileURL(defaults: defaults)
        var object: [String: Any]?
        if let data = try? Data(contentsOf: url),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object = parsed
        }
        let version = (object?["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let release = (object?["release"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = Bundle.main.infoDictionary?["EmLoadRelease"] as? String
        return InstallReceiptInfo(
            version: version?.isEmpty == true ? nil : version,
            release: release?.isEmpty == true ? nil : release,
            tier: AppTier(
                tier: object?["tier"] as? String,
                release: release ?? fallback
            )
        )
    }
}
