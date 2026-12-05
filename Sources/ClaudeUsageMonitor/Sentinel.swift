import Foundation

/// PARADOX Sentinel, the in-app half: tells the owner by email when something this app depends on breaks on a real
/// device (an API changed shape, a file format moved, a server stopped answering).
///
/// The app sends only a signal's key. The server (paradoxica.co.uk/api/sentinel) holds the list of keys each app may
/// raise in `api/_sentinel.json`, and writes the email itself: `[APP] WHAT | ACTION`, then MUST / SHOULD / COULD and
/// what to do. So a key must be added there before the app ships it. Nothing personal is ever sent: the key, a short
/// detail (field names, a status code), the app version and the OS version.
///
/// Usage:
///     Sentinel.report("usage-api-shape", detail: "no five_hour")     // At once (then quiet for a day on this device).
///     Sentinel.failing("usage-api-status", detail: "HTTP 502")       // Only once it has kept failing for an hour.
///     Sentinel.fine("usage-api-status")                              // It works again: restart the clock.
///
/// The app's slug comes from Info.plist `SentinelApp`, else the bundle's name in lower case. Works on macOS and iOS,
/// needs nothing but Foundation, and never blocks or throws: a report that can't be sent is simply dropped.
public enum Sentinel {
    static let endpoint = URL(string: "https://paradoxica.co.uk/api/sentinel")!
    static let quietFor: TimeInterval = 24 * 3600

    static var app: String {
        if let s = Bundle.main.object(forInfoDictionaryKey: "SentinelApp") as? String, !s.isEmpty { return s }
        let name = (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "app"
        return name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    /// Sends the signal now, unless this device already sent it in the last day.
    public static func report(_ key: String, detail: String = "") {
        let defaults = UserDefaults.standard
        let sentKey = "sentinel.sent.\(key)"
        let last = defaults.double(forKey: sentKey)
        let now = Date().timeIntervalSince1970
        if last > 0, now - last < quietFor { return }
        defaults.set(now, forKey: sentKey)
        post(key: key, detail: String(detail.prefix(300)))
    }

    /// Records a failure; reports only when the same key has been failing for `after` seconds without a `fine`.
    public static func failing(_ key: String, detail: String = "", after: TimeInterval = 3600) {
        let defaults = UserDefaults.standard
        let since = "sentinel.failing.\(key)"
        let now = Date().timeIntervalSince1970
        let first = defaults.double(forKey: since)
        if first == 0 { defaults.set(now, forKey: since); return }
        if now - first >= after { report(key, detail: detail) }
    }

    /// The thing works again.
    public static func fine(_ key: String) {
        UserDefaults.standard.removeObject(forKey: "sentinel.failing.\(key)")
    }

    static func post(key: String, detail: String) {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = (info["CFBundleShortVersionString"] as? String) ?? ""
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        let osName = "iOS"
        #else
        let osName = "macOS"
        #endif
        let body: [String: String] = [
            "app": app, "key": key, "detail": detail, "version": version,
            "os": "\(osName) \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        URLSession.shared.dataTask(with: request) { _, _, _ in }.resume()
    }
}
