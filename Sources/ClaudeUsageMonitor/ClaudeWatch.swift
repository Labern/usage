import SwiftUI
import AppKit
import UsageCore

// MARK: - New in Claude Code
//
// Remembers every transcript signature it has seen (UsageCore's
// featureSignatures). The first full scan only learns the baseline; anything
// new after that is a finding, kept with when and in which version it first
// appeared. Touched only on the monitor's scan queue.

struct FeatureFinding: Codable, Identifiable, Equatable {
    var id: String { signature }
    let signature: String
    let firstSeen: Date
    let version: String?
    var seen: Bool
    var description: String { describeSignature(signature) }
}

final class FeatureWatcher {
    private struct Store: Codable {
        var known: Set<String> = []
        var baselined = false
        var findings: [FeatureFinding] = []
    }

    private var store: Store
    private var version: String?
    private var dirty = false
    private static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClaudeUsageMonitor", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("claude-features.json")
    }()

    init() {
        store = (try? Data(contentsOf: Self.url)).flatMap { try? JSONDecoder().decode(Store.self, from: $0) } ?? Store()
    }

    var findings: [FeatureFinding] { store.findings }

    /// Returns true when the line showed something new.
    @discardableResult
    func observe(_ line: String) -> Bool {
        let sigs = featureSignatures(fromLine: line)
        var found = false
        for sig in sigs {
            if sig.hasPrefix("version:") { version = String(sig.dropFirst(8)) }
            guard !store.known.contains(sig) else { continue }
            store.known.insert(sig)
            dirty = true
            if store.baselined {
                store.findings.append(FeatureFinding(signature: sig, firstSeen: Date(), version: version, seen: false))
                found = true
            }
        }
        return found
    }

    /// Called after each scan: the first one becomes the baseline.
    func scanFinished() {
        if !store.baselined { store.baselined = true; dirty = true }
        save()
    }

    func markAllSeen() {
        for i in store.findings.indices { store.findings[i].seen = true }
        dirty = true
        save()
    }

    private func save() {
        guard dirty, let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: Self.url, options: .atomic)
        dirty = false
    }

    /// The findings as a short readable note, newest first.
    static func report(_ findings: [FeatureFinding]) -> String {
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        var out = "# New in Claude Code\n\nFound by Usage in your Claude Code transcripts.\n\n"
        for f in findings.sorted(by: { $0.firstSeen > $1.firstSeen }) {
            out += "- \(f.description) — \(df.string(from: f.firstSeen))"
            if let v = f.version { out += ", Claude Code \(v)" }
            out += "  \n  `\(f.signature)`\n"
        }
        return out
    }
}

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

    var unseenFeatures: [FeatureFinding] { claudeFeatures.filter { !$0.seen } }

    /// Writes the findings to a note, opens it and marks them seen.
    func openFeatureReport() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClaudeUsageMonitor", isDirectory: true)
        let url = dir.appendingPathComponent("New in Claude Code.md")
        try? FeatureWatcher.report(claudeFeatures).write(to: url, atomically: true, encoding: .utf8)
        NSWorkspace.shared.open(url)
        markFeaturesSeen()
    }
}

/// Out of usage: "Tokens < 0" on a small white label, the times beneath it
/// on the black, like the facts beside the wheel.
struct LimitNotice: View {
    let notice: LimitNoticeData

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tokens < 0").font(Brand.sans(12, medium: true)).foregroundStyle(Brand.ground)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Brand.ink)
                .padding(.bottom, 4)
            if let time = notice.newSession { pair("New session at", time) }
            if let wait = notice.refillIn { pair("Refill in", wait) }
            if notice.wrapping {
                Text("Wrapping up…").font(Brand.sans(12)).foregroundStyle(Brand.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pair(_ label: String, _ value: String) -> some View {
        (Text(label + " ").foregroundColor(Brand.muted) + Text(value).foregroundColor(Brand.ink))
            .font(Brand.sans(13)).monospacedDigit()
    }
}

/// "New in Claude Code · 2", only when there is something unseen.
struct FeatureBadge: View {
    let count: Int
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(Brand.ink).frame(width: 4, height: 4)
                Text("New in Claude Code · \(count)").font(Brand.sans(11))
            }
            .foregroundStyle(hover ? Brand.ink : Brand.muted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("See what's new in Claude Code")
        .onHover { h in withAnimation(.easeOut(duration: 0.2)) { hover = h } }
    }
}
