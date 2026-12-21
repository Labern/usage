import Foundation

// MARK: - The pace a burn prediction is measured at
//
// A limit's figure normally climbs from zero at the start of its window, so its pace
// is "what's used so far, over the time since the window began". A Reset Token puts
// the figure back to zero part-way through. Pacing from the window's start then
// spreads a few hours' use over the whole week and the prediction lands weeks away.
//
// Labern's week, 2026-12-21: the week was reset at 21:22; two hours later it stood
// at 26% and the popover said "Predicted token burn at Fri 15:26", a Friday in
// mid-January. At the pace since the reset he ran out at about 07:00 the next
// morning, four hours before the week's own reset.

/// Where a pace is measured from: the moment the figure last fell, and what it fell to.
public struct PaceBaseline: Codable, Equatable {
    public var at: Date
    public var percent: Double
    /// The reset of the window this happened in. A later window starts from zero again.
    public var windowEndsAt: Date

    public init(at: Date, percent: Double, windowEndsAt: Date) {
        self.at = at
        self.percent = percent
        self.windowEndsAt = windowEndsAt
    }
}

/// Two reset times that name the same window (claude.ai's can differ by seconds).
public func sameWindow(_ a: Date, _ b: Date) -> Bool {
    abs(a.timeIntervalSince(b)) < 120
}

/// How far a figure must fall to count as a reset rather than a correction: the
/// whole-number and the precise readings of one figure can differ by up to a point.
public let paceDropThreshold = 1.5

/// The baseline after a new reading of a limit.
/// Kept while the window is the same; replaced when the figure falls within it;
/// dropped when the window changes (the new one is paced from its own start).
public func paceBaseline(_ current: PaceBaseline?, previousPercent: Double?, previousWindowEndsAt: Date?,
                         percent: Double, windowEndsAt: Date?, now: Date = Date()) -> PaceBaseline? {
    guard let windowEndsAt else { return nil }
    var baseline = current.flatMap { sameWindow($0.windowEndsAt, windowEndsAt) ? $0 : nil }
    if let previousPercent, let previousWindowEndsAt, sameWindow(previousWindowEndsAt, windowEndsAt),
       percent < previousPercent - paceDropThreshold {
        baseline = PaceBaseline(at: now, percent: percent, windowEndsAt: windowEndsAt)
    }
    return baseline
}

/// The last fall in a run of readings, oldest first, none of them before `since`.
/// For a window that was reset before this was being watched for: the fetch log has it.
public func lastDrop(in readings: [(at: Date, percent: Double)], since: Date) -> (at: Date, percent: Double)? {
    var found: (at: Date, percent: Double)?
    var previous: Double?
    for reading in readings where reading.at >= since {
        if let previous, reading.percent < previous - paceDropThreshold { found = reading }
        previous = reading.percent
    }
    return found
}

/// When a limit runs out at the pace it has been used at since `start`, where it
/// stood at `startPercent`. nil when nothing has been used since, or too little time
/// has passed to call it a pace.
public func runOutEstimate(percent: Double, since start: Date, from startPercent: Double = 0,
                           now: Date = Date()) -> Date? {
    guard percent < 100 else { return now }
    let elapsed = now.timeIntervalSince(start), used = percent - startPercent
    guard elapsed >= 60, used > 0 else { return nil }
    return now.addingTimeInterval((100 - percent) * elapsed / used)
}

/// The popover's "Predicted token burn at": the pace since the window began, or since
/// the figure last fell within it. Always a time when there is a pace, even one past
/// the reset: hiding those read as broken (Labern, 2026-12-08).
public func burnEstimate(percent: Double?, resetsAt: Date?, windowLength: TimeInterval,
                         baseline: PaceBaseline? = nil, now: Date = Date()) -> Date? {
    guard let percent, percent > 0, let resetsAt else { return nil }
    if let baseline, sameWindow(baseline.windowEndsAt, resetsAt), baseline.at <= now {
        return runOutEstimate(percent: percent, since: baseline.at, from: baseline.percent, now: now)
    }
    return runOutEstimate(percent: percent, since: resetsAt.addingTimeInterval(-windowLength), now: now)
}

// MARK: - Saying a time

/// A time of day the way the menu bar's own clock writes it: "02:18", never "2:18".
/// (`.shortened` drops the leading zero in a 24-hour region, so a burn at "2:18" sat
/// under a reset at "Tue 11:00" in two different styles.)
public func clockText(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
    var style = Date.FormatStyle.dateTime.hour().minute()
    style.locale = locale
    style.timeZone = timeZone
    return date.formatted(style)
}

/// A predicted moment: "21:40" today; "Wed 11:50" within the week; "14 Jan 02:18"
/// beyond it, where a weekday alone would read as this week.
public func burnMomentText(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let time = clockText(date)
    if calendar.isDate(date, inSameDayAs: now) { return time }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: date)).day ?? 0
    if days > 0, days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) + " " + time }
    return date.formatted(.dateTime.day().month(.abbreviated)) + " " + time
}
