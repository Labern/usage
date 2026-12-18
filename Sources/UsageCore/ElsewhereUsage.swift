import Foundation

// MARK: - Usage from outside this Mac's Claude Code
//
// "Usage per turn" reads Claude Code's transcripts in ~/.claude/projects. Chats
// in the Claude app, on claude.ai or on a phone write nothing there, so a day
// spent in them left the list frozen while the account's percentage climbed.
// The percentage is the only trace they leave: a rise with no recent local turn
// to explain it is recorded here as a row of its own.

/// One stretch of use outside this Mac's Claude Code.
public struct ElsewhereEntry: Codable, Identifiable, Equatable {
    public let id: String
    public var percent: Double
    public var lastAt: Date

    public init(id: String = UUID().uuidString, percent: Double, lastAt: Date) {
        self.id = id; self.percent = percent; self.lastAt = lastAt
    }
}

public struct ElsewhereUsage: Codable, Equatable {
    /// A local turn this recent explains a rise.
    public static let localWindow: TimeInterval = 180
    /// A rise waits this long before it counts: claude.ai can tick up before
    /// Claude Code has written the turn that caused it.
    public static let settle: TimeInterval = 45
    /// Rises closer together than this are one stretch, so a long chat is one row.
    public static let mergeGap: TimeInterval = 600
    public static let keep = 10

    public private(set) var entries: [ElsewhereEntry] = []   // newest first
    private var lastPercent: Double?
    private var lastResetsAt: Date?
    private var pending: Double = 0
    private var pendingAt: Date?

    public init() {}

    /// Was there a local turn recent enough to explain a rise seen at `now`?
    public static func isLocal(turnAt: Date?, now: Date) -> Bool {
        guard let turnAt else { return false }
        return now.timeIntervalSince(turnAt) < localWindow
    }

    /// Call with every successful usage response.
    public mutating func observe(percent: Double, resetsAt: Date?, localTurnAt: Date?, now: Date) {
        defer { lastPercent = percent; lastResetsAt = resetsAt }
        guard let last = lastPercent else { return }   // first reading: nothing to compare with

        if Self.isLocal(turnAt: localTurnAt, now: now) {
            pending = 0; pendingAt = nil               // Claude Code's own turns carry it
            return
        }
        if let at = pendingAt, now.timeIntervalSince(at) >= Self.settle {
            commit(pending, at: at)
            pending = 0; pendingAt = nil
        }

        let rise: Double
        if let old = lastResetsAt, let new = resetsAt, abs(old.timeIntervalSince(new)) >= 120 {
            rise = percent                             // a new session: all of it is new
        } else if lastResetsAt == nil, resetsAt != nil {
            rise = percent                             // the first message of a session
        } else {
            rise = percent - last
        }
        if rise > 0 { pending += rise; pendingAt = pendingAt ?? now }
    }

    private mutating func commit(_ percent: Double, at: Date) {
        if let newest = entries.first, at.timeIntervalSince(newest.lastAt) < Self.mergeGap {
            entries[0].percent += percent
            entries[0].lastAt = at
        } else {
            entries.insert(ElsewhereEntry(percent: percent, lastAt: at), at: 0)
            entries = Array(entries.prefix(Self.keep))
        }
    }
}
