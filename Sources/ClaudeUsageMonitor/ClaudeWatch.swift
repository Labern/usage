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
    var title: String
    var lines: [String]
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
        let time: (Date) -> String = { date in
            Calendar.current.isDateInToday(date)
                ? date.formatted(date: .omitted, time: .shortened)
                : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        let kind = limitTypeName(event.limitType)
        let resets = event.resetsAt ?? (kind == "weekly" ? syncState.weeklyResetsAt : syncState.sessionResetsAt)
        var lines: [String] = []
        if isWrappingUp { lines.append("Claude is wrapping up what it was doing.") }
        if kind != "weekly", let weekly = syncState.weeklyPercent {
            var line = String(format: "Weekly: %.0f%% left", max(0, 100 - weekly))
            if let w = syncState.weeklyResetsAt { line += " · resets \(time(w))" }
            lines.append(line)
        }
        if let top = syncState.topModelPercent {
            lines.append(String(format: "%@: %.0f%% left", syncState.topModelName.map(prettyModelName) ?? "Top model", max(0, 100 - top)))
        }
        return LimitNoticeData(
            title: resets.map { "Out of \(kind) usage until \(time($0))" } ?? "Out of \(kind) usage",
            lines: lines
        )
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

/// A hairline box: the title in white, each line in grey. A quiet pulse on the
/// dot while Claude is wrapping up; Reduce Motion holds it still.
struct LimitNotice: View {
    let notice: LimitNoticeData
    var wrapping: Bool = false
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(Brand.ink).frame(width: 5, height: 5)
                    .opacity(wrapping && pulse ? 0.25 : 1)
                Text(notice.title).font(Brand.sans(13)).foregroundStyle(Brand.ink)
            }
            ForEach(notice.lines, id: \.self) { line in
                Text(line).font(Brand.sans(12)).foregroundStyle(Brand.muted).padding(.leading, 13)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .overlay(Rectangle().strokeBorder(Brand.hairlineInk, lineWidth: 1))
        .onAppear {
            guard wrapping, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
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
