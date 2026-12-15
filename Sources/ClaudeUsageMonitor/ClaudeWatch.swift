import SwiftUI
import AppKit
import UsageCore

// MARK: - The out-of-usage notice

struct LimitNoticeData: Equatable {
    var newSession: String?
    var refillIn: String?
    var wrapping: Bool
    /// Limit resets the user can spend right now to get going again (each one
    /// clears the five-hour session); nil or 0 hides the line.
    var resets: Int? = nil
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
            // claude.ai checked since the limit was hit and you're below 99%: you're back
            // (a Reset Token was used, or the session reset early). Fresh data wins.
            if let fetched = syncState.lastFetchAt, fetched > event.timestamp,
               let percent = syncState.sessionPercent, percent < 99 { return nil }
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
        guard let event = activeLimit else {
            // claude.ai says the week or the session is used up, whether or not Claude Code has said so yet.
            if weeklyExhausted, let resets = syncState.weeklyResetsAt {
                return LimitNoticeData(newSession: weeklyResetText, refillIn: durationUntil(resets),
                                       wrapping: false, resets: limitResets?.total)
            }
            guard sessionExhausted, let resets = syncState.sessionResetsAt else { return nil }
            return LimitNoticeData(newSession: resets.formatted(date: .omitted, time: .shortened),
                                   refillIn: durationUntil(resets), wrapping: false, resets: limitResets?.total)
        }
        let resets = event.resetsAt
            ?? (limitTypeName(event.limitType) == "weekly" ? syncState.weeklyResetsAt : syncState.sessionResetsAt)
        let time = resets.map { date in
            Calendar.current.isDateInToday(date)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return LimitNoticeData(newSession: time, refillIn: resets.map(durationUntil), wrapping: isWrappingUp,
                               resets: limitResets?.total)
    }

}

/// Out of usage: one white bar the full width of the popover, black type,
/// three things spread across it: "Tokens < 0", "Wrapping up…" (only while
/// Claude is finishing past the limit), "Refill in 48 min". When limit
/// resets are left, a second line says so and opens claude.ai to spend one.
struct LimitNotice: View {
    let notice: LimitNoticeData

    var body: some View {
        VStack(spacing: 6) {
            topLine
            if (notice.resets ?? 0) > 0 {
                Rectangle().fill(Brand.ground.opacity(0.18)).frame(height: 1)
                resetLine
            }
        }
        .lineLimit(1)
        .foregroundStyle(Brand.ground)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Brand.ink)
    }

    private var topLine: some View {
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
    }

    private var resetLine: some View {
        let n = notice.resets ?? 0
        return Button {
            NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!)
        } label: {
            HStack(spacing: 0) {
                Text("\(n) Reset Token\(n == 1 ? "" : "s") available").font(Brand.sans(12, medium: true))
                Spacer(minLength: 12)
                Text("Use one on claude.ai ↗").font(Brand.sans(12))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Opens claude.ai ▸ Settings ▸ Usage, where you can spend a reset")
    }
}
