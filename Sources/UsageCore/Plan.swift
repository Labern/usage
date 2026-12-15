import Foundation

/// The user's Claude plan, as claude.ai's organisation record states it
/// (`/api/organizations/{org}`: `rate_limit_tier`, `analytics_subscription_plan`,
/// `capabilities`), and which limits that plan has.
///
/// Seen for Ultra (2026-12-15): `rate_limit_tier` "default_claude_max_20x",
/// `analytics_subscription_plan` "claude_max 20x", `capabilities` ["chat", "claude_max"].
/// Anthropic renamed the plans but kept the old codes: Claude's own app shows
/// max_20x as "Ultra" and max_5x as "Max". Ultra still has a five-hour session.
public struct ClaudePlan: Codable, Equatable {
    /// The tier string the name came from, kept for the fetch log and Sentinel.
    public var tier: String
    /// What the popover shows: "Ultra", "Max 20x", "Pro", …
    public var name: String
    /// Whether the plan has a five-hour session. A plan's name can't say:
    /// the usage response decides (`usageHasSession`), so this stays true.
    public var hasSessionLimit: Bool

    public init(tier: String, name: String, hasSessionLimit: Bool) {
        self.tier = tier
        self.name = name
        self.hasSessionLimit = hasSessionLimit
    }
}

/// The plan from an organisation record. nil when the record says nothing
/// recognisable, so the app keeps its last known plan rather than guessing.
public func parsePlan(organization org: [String: Any]) -> ClaudePlan? {
    let tier = (org["rate_limit_tier"] as? String) ?? ""
    let analytics = (org["analytics_subscription_plan"] as? String) ?? ""
    let capabilities = (org["capabilities"] as? [String]) ?? []
    let all = ([tier, analytics] + capabilities).joined(separator: " ")
    guard let name = planName(from: all) else { return nil }
    let raw = !tier.isEmpty ? tier : (!analytics.isEmpty ? analytics : capabilities.joined(separator: ","))
    return ClaudePlan(tier: raw, name: name, hasSessionLimit: true)
}

/// The plan from the usage response's own tier stamp
/// (`cedar_ember.event_props.tier`, e.g. "claude_max_20x"): a fallback for
/// when the organisation record can't be read.
public func parsePlan(usage json: [String: Any]) -> ClaudePlan? {
    guard let ember = json["cedar_ember"] as? [String: Any],
          let props = ember["event_props"] as? [String: Any],
          let tier = props["tier"] as? String,
          let name = planName(from: tier)
    else { return nil }
    return ClaudePlan(tier: tier, name: name, hasSessionLimit: true)
}

/// "default_claude_max_20x" → "Ultra", the name Claude's own app gives it.
/// Order matters: the most specific first.
public func planName(from text: String) -> String? {
    let t = text.lowercased()
    if t.contains("ultra") { return "Ultra" }
    if t.contains("max_20x") || t.contains("max 20x") || t.contains("20x") { return "Ultra" }
    if t.contains("max_5x") || t.contains("max 5x") || t.contains("5x") { return "Max" }
    if t.contains("enterprise") { return "Enterprise" }
    if t.contains("team") { return "Team" }
    if t.contains("max") { return "Max" }
    if t.contains("pro") { return "Pro" }
    if t.contains("free") { return "Free" }
    return nil
}

/// Whether the usage response carries a five-hour session at all: a
/// `five_hour` block, or a `limits` entry of kind "session".
public func usageHasSession(_ json: [String: Any]) -> Bool {
    if json["five_hour"] is [String: Any] { return true }
    if let limits = json["limits"] as? [[String: Any]] {
        return limits.contains { ($0["kind"] as? String) == "session" }
    }
    return false
}

/// When a weekly limit resets, said the way a person would: the time alone
/// if it's today, otherwise the day and the time ("Mon 11:00").
public func resetMomentText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    if calendar.isDate(date, inSameDayAs: now) {
        return date.formatted(date: .omitted, time: .shortened)
    }
    return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
}
