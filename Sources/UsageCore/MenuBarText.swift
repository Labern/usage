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

/// How much of an allowance is used, in whole percents. claude.ai rounds up, so 99.1
/// arrives as 100: that reads 99 while there's anything left, and 100 only when it's spent.
public func usedPercent(_ block: [String: Any], whole: String = "utilization", precise: String = "utilization_precise") -> Double? {
    guard let used = (block[whole] as? NSNumber)?.doubleValue else { return nil }
    let locked = block["locked_reason"] is String       // claude.ai itself says it's closed
    if used >= 100, !locked, let exact = (block[precise] as? NSNumber)?.doubleValue, exact < 100 { return 99 }
    return used
}
