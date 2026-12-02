import Foundation

// MARK: - Usage-limit events in Claude Code transcripts
//
// Claude Code writes two lines when a plan limit is hit (seen 2026-12-02,
// Claude Code 2.1.334, desktop app):
//
// 1. Wrapping up: a meta user line with `"usageLimitNote": "wrap_up"`. The
//    limit has been reached and Claude has a short grace allowance to finish
//    what it is doing. The desktop app shows "Wrapped up past your usage limit".
//    When the limit lifts, a later line carries `"usageLimitNote": "release"`.
// 2. Refused: an assistant line with `"apiError": "usage_limit_reached"` and
//    a `quotaLimits` object: `resetsAt` (Unix seconds), `rateLimitType`
//    ("five_hour", "seven_day", …), `overageStatus`, `upgradePaths`.

public struct LimitEvent: Equatable {
    public enum Kind: String { case wrapUp, reached, release }
    public let kind: Kind
    public let timestamp: Date
    public let resetsAt: Date?
    /// "five_hour", "seven_day", or whatever Claude Code reports.
    public let limitType: String?
    public let sessionPath: String

    public init(kind: Kind, timestamp: Date, resetsAt: Date?, limitType: String?, sessionPath: String) {
        self.kind = kind; self.timestamp = timestamp; self.resetsAt = resetsAt
        self.limitType = limitType; self.sessionPath = sessionPath
    }
}

public func parseLimitEvent(fromLine line: String, sessionPath: String = "") -> LimitEvent? {
    // Cheap test first: the launch scan reads hundreds of MB of history.
    guard line.contains("usageLimitNote") || line.contains("usage_limit_reached"),
          let data = line.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    let timestamp = (obj["timestamp"] as? String).flatMap(parseUsageDate) ?? Date()

    if obj["usageLimitNote"] as? String == "release" {
        return LimitEvent(kind: .release, timestamp: timestamp, resetsAt: nil, limitType: nil, sessionPath: sessionPath)
    }
    if obj["usageLimitNote"] as? String == "wrap_up" {
        return LimitEvent(kind: .wrapUp, timestamp: timestamp, resetsAt: nil, limitType: nil, sessionPath: sessionPath)
    }
    if obj["apiError"] as? String == "usage_limit_reached" {
        let quota = (obj["quotaLimits"] as? [String: Any])
            ?? ((obj["apiErrorParams"] as? [String: Any])?["rate_limit_info"] as? [String: Any])
        let resets = (quota?["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return LimitEvent(kind: .reached, timestamp: timestamp, resetsAt: resets,
                          limitType: quota?["rateLimitType"] as? String, sessionPath: sessionPath)
    }
    return nil
}

/// "five_hour" → "session", "seven_day" → "weekly"; anything new reads as-is.
public func limitTypeName(_ raw: String?) -> String {
    switch raw {
    case "five_hour": return "session"
    case "seven_day": return "weekly"
    case let other?: return other.replacingOccurrences(of: "_", with: " ")
    case nil: return "session"
    }
}

// MARK: - New features in Claude Code
//
// Every transcript line is reduced to short signatures: its record type, its
// top-level keys, and the values of a few fields that name behaviour. A
// signature never seen before is something new in Claude Code.

public func featureSignatures(fromLine line: String) -> [String] {
    // Huge lines are request blobs: take only their type, without parsing.
    if line.utf8.count > 20_000 {
        let head = String(line.prefix(400))
        if let r = head.range(of: #""type"\s*:\s*"([^"]+)""#, options: .regularExpression) {
            let match = head[r]
            if let q = match.dropLast().lastIndex(of: "\"") {
                return ["type:" + match[match.index(after: q)..<match.index(before: match.endIndex)]]
            }
        }
        return []
    }
    guard let data = line.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let type = obj["type"] as? String else { return [] }
    var out = ["type:\(type)"]
    if let subtype = obj["subtype"] as? String { out.append("subtype:\(type).\(subtype)") }
    for key in obj.keys { out.append("key:\(type).\(key)") }
    for field in ["usageLimitNote", "apiError", "error", "entrypoint", "promptSource", "permissionMode"] {
        if let value = obj[field] as? String { out.append("\(field):\(value)") }
    }
    if let quota = obj["quotaLimits"] as? [String: Any] {
        if let t = quota["rateLimitType"] as? String { out.append("rateLimitType:\(t)") }
        for path in quota["upgradePaths"] as? [String] ?? [] { out.append("upgradePath:\(path)") }
    }
    if let version = obj["version"] as? String { out.append("version:\(version)") }
    return out
}

/// What a signature means, in words.
public func describeSignature(_ sig: String) -> String {
    let parts = sig.split(separator: ":", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return sig }
    let (kind, value) = (parts[0], parts[1])
    switch kind {
    case "version": return "Claude Code updated to \(value)"
    case "type": return "New kind of transcript record: \(value)"
    case "subtype": return "New record variant: \(value)"
    case "key": return "New field on \(value.replacingOccurrences(of: ".", with: " records: "))"
    case "usageLimitNote": return "New usage-limit note: \(value)"
    case "apiError": return "New API error: \(value)"
    case "rateLimitType": return "New kind of limit: \(value)"
    case "upgradePath": return "New upgrade path offered: \(value)"
    default: return "New \(kind): \(value)"
    }
}
