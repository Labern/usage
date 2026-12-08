import Foundation

// MARK: - Limit resets and usage credits, from claude.ai's own usage JSON
//
// Both come from `/api/organizations/{org}/usage?cedar_ember=1` (the same
// call claude.ai/settings/usage makes): resets in `cedar_ember.grants`,
// credits in `spend`. Field names checked against the live response,
// 2026-12-03.

public struct LimitResets: Equatable {
    public enum Kind: Equatable { case full, model }
    public struct Group: Equatable {
        public let kind: Kind
        public let count: Int
        /// The soonest a reset in this group expires.
        public let endsAt: Date?
    }
    public let groups: [Group]
    public var total: Int { groups.reduce(0) { $0 + $1.count } }
    public var soonestExpiry: Date? { groups.compactMap(\.endsAt).min() }
}

/// nil when the response has no resets block at all (not asked for, or the
/// feature is gone); a value with `total == 0` when there are none left.
public func parseLimitResets(_ json: [String: Any], now: Date = Date()) -> LimitResets? {
    guard let ce = json["cedar_ember"] as? [String: Any] else { return nil }
    let grants = ce["grants"] as? [[String: Any]] ?? []
    var full = (0, [Date]()), model = (0, [Date]())
    for g in grants {
        let left = (g["resets_left"] as? NSNumber)?.intValue ?? 0
        guard left > 0, (g["paused"] as? Bool) != true else { continue }
        let ends = (g["ends_at"] as? String).flatMap(parseUsageDate)
        if let ends, ends <= now { continue }
        // A full reset clears the weekly limit; a model reset gives back only what that model used.
        let clears = g["clears"] as? [String] ?? []
        let isFull = clears.contains("seven_day") && (g["gives_back_weekly"] as? Bool) != true
        if isFull { full.0 += left; if let ends { full.1.append(ends) } }
        else { model.0 += left; if let ends { model.1.append(ends) } }
    }
    var groups: [LimitResets.Group] = []
    if full.0 > 0 { groups.append(.init(kind: .full, count: full.0, endsAt: full.1.min())) }
    if model.0 > 0 { groups.append(.init(kind: .model, count: model.0, endsAt: model.1.min())) }
    return LimitResets(groups: groups)
}

public struct UsageCredits: Equatable {
    public let enabled: Bool
    public let currency: String
    public let exponent: Int
    /// Spent this period, in minor units (pence).
    public let usedMinor: Int
    /// The monthly cap, in minor units; 0 when none is set.
    public let limitMinor: Int
    /// Prepaid balance, in minor units, when the account has one.
    public let balanceMinor: Int?

    public var remainingMinor: Int { max(0, limitMinor - usedMinor) }

    public func format(_ minor: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        f.locale = Locale(identifier: currency == "GBP" ? "en_GB" : (currency == "EUR" ? "en_IE" : "en_US"))
        let value = Double(minor) / pow(10, Double(exponent))
        f.maximumFractionDigits = value == value.rounded() ? 0 : exponent
        f.minimumFractionDigits = f.maximumFractionDigits
        return f.string(from: NSNumber(value: value)) ?? "\(value) \(currency)"
    }

    /// "£12/£50", "£8.50" (balance only), or "Off".
    public var summary: String {
        if limitMinor > 0 { return "\(format(remainingMinor))/\(format(limitMinor))" }
        if let b = balanceMinor { return format(b) }
        return enabled ? format(0) : "Off"
    }
}

public func parseUsageCredits(_ json: [String: Any]) -> UsageCredits? {
    guard let spend = json["spend"] as? [String: Any] else { return nil }
    func money(_ any: Any?) -> (minor: Int, currency: String, exp: Int)? {
        guard let m = any as? [String: Any], let minor = (m["amount_minor"] as? NSNumber)?.intValue else { return nil }
        return (minor, m["currency"] as? String ?? "USD", (m["exponent"] as? NSNumber)?.intValue ?? 2)
    }
    let used = money(spend["used"]), limit = money(spend["limit"])
    let balance = money((spend["balance"] as? [String: Any])?["money"]) ?? money(spend["balance"])
    let ref = used ?? limit ?? balance
    return UsageCredits(enabled: spend["enabled"] as? Bool ?? false,
                        currency: ref?.currency ?? "USD", exponent: ref?.exp ?? 2,
                        usedMinor: used?.minor ?? 0, limitMinor: limit?.minor ?? 0,
                        balanceMinor: balance?.minor)
}
