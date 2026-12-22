import Foundation

// MARK: - Claude use this Mac's transcripts can't see
//
// Usage reads turns from Claude Code's files on this Mac. Chats, cloud sessions
// and the phone write none, but they spend the same week. claude.ai gives the
// week to a tenth of a percent (`seven_day.utilization_precise`) and splits it by
// where it went (`seven_day_breakdown.rows`): what the week rose by, less what
// the local turns account for, is the work done elsewhere.

/// A stretch of use outside this Mac's transcripts: one row in the turns list.
public struct ElsewhereUse: Codable, Equatable {
    public var id: String
    public var name: String
    public var percent: Double
    public var timestamp: Date

    public init(id: String = UUID().uuidString, name: String, percent: Double, timestamp: Date) {
        self.id = id; self.name = name; self.percent = percent; self.timestamp = timestamp
    }
}

public let elsewhereDefaultName = "Claude app / web"

/// One row of claude.ai's own split of the week ("Chats", "Cowork", "Claude Code").
public struct WeekShare: Codable, Equatable {
    public var key: String
    public var name: String
    public var percent: Double
    public init(key: String, name: String, percent: Double) { self.key = key; self.name = name; self.percent = percent }
}

public func parseWeekShares(_ json: [String: Any]) -> [WeekShare] {
    let rows = (json["seven_day_breakdown"] as? [String: Any])?["rows"] as? [[String: Any]] ?? []
    return rows.compactMap { row in
        guard let key = row["key"] as? String, let name = row["display_name"] as? String,
              let percent = (row["percent_of_limit"] as? NSNumber)?.doubleValue else { return nil }
        return WeekShare(key: key, name: name, percent: percent)
    }
}

/// The week as finely as claude.ai gives it.
public func preciseWeeklyPercent(_ json: [String: Any]) -> Double? {
    guard let week = json["seven_day"] as? [String: Any] else { return nil }
    return ((week["utilization_precise"] ?? week["utilization"]) as? NSNumber)?.doubleValue
        ?? (week["utilization"] as? NSNumber)?.doubleValue
}

/// How much of a rise in the week was not this Mac's own turns. nil below 0.1:
/// claude.ai's figure is no finer than that.
public func elsewherePercent(rise: Double, localCost: Double, factor: Double?) -> Double? {
    // Local turns with nothing yet to price them by: give them the whole rise.
    if localCost > 0, factor == nil { return nil }
    let left = rise - localCost * (factor ?? 0)
    return left >= 0.095 ? left : nil
}

/// The week's percent per unit of local cost, learned from each rise. Work done
/// elsewhere at the same time can only push a reading up, so a higher reading
/// moves the figure a little and a lower one moves it more.
public func learnedWeeklyFactor(previous: Double?, rise: Double, localCost: Double) -> Double? {
    guard rise > 0, localCost > 0 else { return previous }
    let seen = rise / localCost
    guard let previous, previous > 0 else { return seen }
    // The ratio has no ceiling: a little local work while a lot is done elsewhere (a cloud
    // session) reads thousands of times too high, and a twentieth of that swamped the
    // figure, pricing every local turn after it absurdly. One reading counts for ten times
    // the figure at most.
    let reading = min(seen, previous * 10)
    return previous + (reading - previous) * (reading < previous ? 0.3 : 0.05)
}

/// Which of claude.ai's rows moved most. Its rows are whole percents, so often
/// none has; then the stretch keeps the name it had, or the plain one.
public func elsewhereName(previous: [WeekShare], current: [WeekShare], hadLocalTurns: Bool) -> String? {
    let moved = current.compactMap { row -> (name: String, by: Double)? in
        if hadLocalTurns, row.key == "claude_code" { return nil }
        guard let old = previous.first(where: { $0.key == row.key }), row.percent > old.percent else { return nil }
        return (row.name, row.percent - old.percent)
    }
    return moved.max { $0.by < $1.by }?.name
}

/// Adds a rise to the list, newest first. A stretch of work is one row that
/// grows; ten quiet minutes, or a different kind of work, starts another.
public func addingElsewhere(_ percent: Double, name: String?, at now: Date, to list: [ElsewhereUse]) -> [ElsewhereUse] {
    var list = list
    if let last = list.first, now.timeIntervalSince(last.timestamp) < 600,
       name == nil || name == last.name || last.name == elsewhereDefaultName {
        list[0].percent += percent
        list[0].timestamp = now
        if let name { list[0].name = name }
    } else {
        list.insert(ElsewhereUse(name: name ?? elsewhereDefaultName, percent: percent, timestamp: now), at: 0)
    }
    return Array(list.prefix(10))
}
