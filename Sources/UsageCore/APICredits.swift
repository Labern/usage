import Foundation

// MARK: - API credits, from the Claude Console
//
// `platform.claude.com/api/organizations/{org}/prepaid/credits`, the call behind the
// Console's Billing page (shape checked live, 2026-12-18). `amount` is everything left,
// bought and included; each grant is itemised in `tranches` (bought) and `promo_tranches`
// (included with a plan). Amounts are in minor units.

/// What's left of what was granted ("$42.50/$50"), in the same form as usage credits.
/// Only the amount left when the grants don't add up to it.
public func parseAPICredits(_ json: [String: Any]) -> UsageCredits? {
    guard let left = (json["amount"] as? NSNumber)?.intValue else { return nil }
    let grants = (json["tranches"] as? [[String: Any]] ?? []) + (json["promo_tranches"] as? [[String: Any]] ?? [])
    func sum(_ key: String) -> Int? {
        let values = grants.compactMap { ($0[key] as? NSNumber)?.intValue }
        return values.count == grants.count ? values.reduce(0, +) : nil
    }
    var total = 0
    if !grants.isEmpty, let remaining = sum("remaining_amount_minor_units"), let granted = sum("granted_amount_minor_units"),
       abs(remaining - left) <= grants.count,       // each grant is rounded on its own
       granted >= left { total = granted }
    return UsageCredits(enabled: true, currency: json["currency"] as? String ?? "USD", exponent: 2,
                        usedMinor: max(0, total - left), limitMinor: total, balanceMinor: left)
}

/// The organisation the API belongs to: a Claude plan and the Console are separate ones.
public func apiOrganizationID(_ organizations: [[String: Any]], preferred: String? = nil) -> String? {
    let ids = organizations.filter { ($0["capabilities"] as? [String] ?? []).contains("api") }
        .compactMap { $0["uuid"] as? String }
    if let preferred, ids.contains(preferred) { return preferred }
    return ids.first
}
