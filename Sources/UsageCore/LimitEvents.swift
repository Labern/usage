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

// MARK: - Does a reported limit stop everything?

/// What a reported limit covers. A model's own weekly allowance (Fable) is not
/// the account's: when it's spent, every other model still works.
public enum LimitScope { case session, weekly, model, unknown }

public func limitScope(_ raw: String?) -> LimitScope {
    switch raw {
    case "five_hour": return .session
    case "seven_day": return .weekly
    case let other? where other.hasPrefix("seven_day_"): return .model   // "seven_day_opus", "seven_day_overage_included"…
    default: return .unknown
    }
}

/// The account's figures as claude.ai last gave them.
public struct LimitFigures {
    public var fetchedAt: Date?
    public var hasSession: Bool
    public var sessionPercent: Double?
    public var sessionResetsAt: Date?
    public var weeklyPercent: Double?
    public var weeklyResetsAt: Date?

    public init(fetchedAt: Date?, hasSession: Bool, sessionPercent: Double?, sessionResetsAt: Date?,
                weeklyPercent: Double?, weeklyResetsAt: Date?) {
        self.fetchedAt = fetchedAt; self.hasSession = hasSession
        self.sessionPercent = sessionPercent; self.sessionResetsAt = sessionResetsAt
        self.weeklyPercent = weeklyPercent; self.weeklyResetsAt = weeklyResetsAt
    }
}

/// Is the whole account still out because of this event? Fresh claude.ai figures win.
public func limitStillApplies(_ event: LimitEvent, figures: LimitFigures, now: Date = Date()) -> Bool {
    let scope = limitScope(event.limitType)
    // A plan without a five-hour session (Ultra) is judged by its week.
    let byWeek = scope == .weekly || !figures.hasSession
    let percent = byWeek ? figures.weeklyPercent : figures.sessionPercent

    switch event.kind {
    case .release:
        return false
    case .reached:
        if scope == .model { return false }
        // claude.ai checked since the limit was hit and you're below 99%: you're back
        // (a Reset Token was used, or it reset early), or it was never the account's limit.
        // A limit of a kind we don't know may be one model's, so at 99% it doesn't count either.
        if let fetched = figures.fetchedAt, fetched > event.timestamp, let percent,
           percent < (scope == .unknown ? 100 : 99) { return false }
        let resets = event.resetsAt ?? (byWeek ? figures.weeklyResetsAt : figures.sessionResetsAt)
        return resets.map { $0 > now } ?? false
    case .wrapUp:
        // A wrap-up line carries no reset time, so the real usage decides:
        // if usage has since reset, the limit is over.
        // At 99% there's still something left, so only a fresh line counts.
        let fresh = now.timeIntervalSince(event.timestamp) < 15 * 60
        if let percent { return percent >= 100 || (percent >= 99 && fresh) }
        return fresh
    }
}
