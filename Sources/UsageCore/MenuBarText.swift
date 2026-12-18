import Foundation

/// The plan's tag before the figure: "[Ultra] 75%".
public let ultraTag = "[Ultra] "

/// The menu bar text, then shorter versions, best first. Content comes before the plan's
/// tag: at every length the tag goes before any content does.
/// "[Ultra] 75% › Resets Tue 11:00" → "75% › Resets Tue 11:00" → "[Ultra] 75%" → "75%".
public func menuBarCandidates(_ text: String, separator: String, tag: String = ultraTag) -> [String] {
    let parts = text.components(separatedBy: separator)
    return (1...parts.count).reversed().flatMap { count -> [String] in
        let version = parts.prefix(count).joined(separator: separator)
        return version.hasPrefix(tag) ? [version, String(version.dropFirst(tag.count))] : [version]
    }
}

/// "79%", or "78.1%" with Settings › Decimals on.
public func percentText(_ value: Double, decimals: Bool) -> String {
    String(format: decimals ? "%.1f%%" : "%.0f%%", value)
}
