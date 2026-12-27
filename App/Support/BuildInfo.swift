import Foundation

/// Version, update link and — for development-signed builds — the date the
/// provisioning profile (and therefore the app) stops launching.
struct BuildInfo {
    static let current = BuildInfo(bundle: .main)

    let version: String
    let build: String
    let expiresAt: Date?
    let updateURL: URL?

    init(bundle: Bundle) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        expiresAt = Self.provisioningExpiry(in: bundle)
        let host =
            (bundle.object(forInfoDictionaryKey: "SplotchOTAHost") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        updateURL = (host.isEmpty || host.hasPrefix("$(")) ? nil : URL(string: "https://\(host)/splotch")
    }

    var versionString: String { "\(version) (\(build))" }

    var daysLeft: Int? {
        guard let expiresAt else { return nil }
        return Calendar.current.dateComponents([.day], from: Date(), to: expiresAt).day
    }

    /// Shown on the home screen when the build is close to expiring.
    var expiryWarning: String? {
        guard let days = daysLeft, days <= 21 else { return nil }
        if days <= 0 { return "This copy of Splotch needs updating. Ask a grown-up!" }
        return "Splotch needs an update in \(days) day\(days == 1 ? "" : "s"). Ask a grown-up!"
    }

    /// `embedded.mobileprovision` is a CMS-signed plist; the XML is stored in the clear.
    static func provisioningExpiry(in bundle: Bundle) -> Date? {
        guard
            let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
            let data = try? Data(contentsOf: url),
            let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8)),
            start.lowerBound < end.upperBound
        else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any]
        return plist?["ExpirationDate"] as? Date
    }
}
