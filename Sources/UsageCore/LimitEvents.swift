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
    JSONL.withBytes(line) { parseLimitEvent(fromBytes: $0, sessionPath: sessionPath) }
}

public func parseLimitEvent(fromBytes line: UnsafeRawBufferPointer, sessionPath: String = "") -> LimitEvent? {
    // Cheap byte test first: the launch scan reads hundreds of MB of history.
    guard JSONL.contains(line, JSONL.limitNote) || JSONL.contains(line, JSONL.limitReached),
          let obj = JSONL.object(line) else { return nil }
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
