import SwiftUI
import AppKit
import UsageCore

// MARK: - The out-of-usage notice

struct LimitNoticeData: Equatable {
    var newSession: String?
    var refillIn: String?
    var wrapping: Bool
}

extension UsageMonitor {
    /// The limit Claude Code last reported, while it still applies.
    var activeLimit: LimitEvent? {
        guard let event = limitEvent else { return nil }
        let now = Date()
        switch event.kind {
        case .release:
            return nil
        case .reached:
            return (event.resetsAt ?? syncState.sessionResetsAt).map { $0 > now } == true ? event : nil
        case .wrapUp:
            // A wrap-up line carries no reset time, so the real usage decides:
            // if the session has since reset, the limit is over.
            if let percent = syncState.sessionPercent { return percent >= 99 ? event : nil }
            return now.timeIntervalSince(event.timestamp) < 15 * 60 ? event : nil
        }
    }

    var isWrappingUp: Bool {
        guard let event = activeLimit, event.kind == .wrapUp else { return false }
        return Date().timeIntervalSince(event.timestamp) < 15 * 60
    }

    var limitNotice: LimitNoticeData? {
        guard let event = activeLimit else { return nil }
        let resets = event.resetsAt
            ?? (limitTypeName(event.limitType) == "weekly" ? syncState.weeklyResetsAt : syncState.sessionResetsAt)
        let time = resets.map { date in
            Calendar.current.isDateInToday(date)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return LimitNoticeData(newSession: time, refillIn: resets.map(durationUntil), wrapping: isWrappingUp)
    }

}

/// Out of usage: one white bar the full width of the popover, black type,
/// three things spread across it: "Tokens < 0", "Wrapping up…" (only while
/// Claude is finishing past the limit), "Refill in 48 min".
struct LimitNotice: View {
    let notice: LimitNoticeData

    var body: some View {
        HStack(spacing: 0) {
            Text("Tokens < 0").font(Brand.sans(12, medium: true))
            if notice.wrapping {
                Spacer(minLength: 12)
                Text("Wrapping up…").font(Brand.sans(12))
            }
            Spacer(minLength: 12)
            if let wait = notice.refillIn {
                Text("Refill in \(wait)").font(Brand.sans(12)).monospacedDigit()
            }
        }
        .lineLimit(1)
        .foregroundStyle(Brand.ground)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Brand.ink)
    }
}
