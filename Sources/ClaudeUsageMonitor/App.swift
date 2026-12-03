import SwiftUI
import Foundation
import AppKit
import Combine
import ServiceManagement
import Carbon.HIToolbox
import UsageCore

// MARK: - Theme

extension Color {
    static let bgDeep = Color(red: 0.059, green: 0.047, blue: 0.161)   // #0f0c29
    static let bgMid  = Color(red: 0.188, green: 0.169, blue: 0.388)   // #302b63
    static let accentTeal   = Color(red: 0.369, green: 0.918, blue: 0.831) // #5eead4
    static let accentViolet = Color(red: 0.655, green: 0.545, blue: 0.980) // #a78bfa
    static let accentPink   = Color(red: 0.957, green: 0.447, blue: 0.714) // #f472b6
}

func menuBarSeparator(_ style: SeparatorStyle) -> String { "  \(style.glyph)  " }

func gaugeColor(for percent: Double) -> Color {
    switch percent {
    case ..<50: return .accentTeal
    case 50..<80: return Color(red: 0.98, green: 0.75, blue: 0.35)
    default: return Color(red: 0.96, green: 0.35, blue: 0.4)
    }
}

// MARK: - InsightTone color (view-layer extension; InsightTone itself is in UsageCore)

extension InsightTone {
    var color: Color {
        switch self {
        case .info:    return .accentViolet
        case .warning: return .accentPink
        case .good:    return .accentTeal
        }
    }
}

// MARK: - Real usage state, persisted to disk

struct SyncState: Codable {
    var sessionPercent: Double?
    var sessionResetsAt: Date?
    var weeklyPercent: Double?
    var weeklyResetsAt: Date?
    /// The model-scoped weekly limit (e.g. Fable) from the API's `limits` array —
    /// % of that model's own weekly allowance used, same semantics as weeklyPercent.
    var topModelPercent: Double?
    var topModelName: String?
    var lastFetchAt: Date?
    var lastFetchFailed: Bool = false
    var hasConnectedOnce: Bool = false
    /// Learned ratio: (API % delta) / (sum of turn weightedCosts since last delta).
    /// nil until the API has ticked at least once while the app was running.
    var calibrationFactor: Double?
    /// Running sum of turn weightedCosts since the last observed API tick.
    /// Persisted so a relaunch doesn't reset mid-window accumulation.
    var accumulatedWeightedCost: Double = 0

    static let empty = SyncState()
}

let stateFileURL: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ClaudeUsageMonitor")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("state.json")
}()

func loadSyncState() -> SyncState {
    guard let data = try? Data(contentsOf: stateFileURL),
          let decoded = try? JSONDecoder().decode(SyncState.self, from: data)
    else { return .empty }
    return decoded
}

func saveSyncState(_ state: SyncState) {
    guard let data = try? JSONEncoder().encode(state) else { return }
    try? data.write(to: stateFileURL, options: .atomic)
}

// MARK: - JSONL tailing across ALL local Claude Code sessions on this Mac

/// Positions an auxiliary window (Settings, Insights, Turn History) just
/// below and to the right of the menu bar icon, instead of screen-centered —
/// centered windows tend to land underneath whatever you were just looking
/// at. Falls back to centering if the button isn't available for some reason.
/// Native controls (segmented pickers, checkboxes) render with light-mode
/// label colors by default — black text on our dark gradient backgrounds is
/// unreadable when deselected. Forcing dark appearance on the window fixes
/// it at the source instead of fighting each control's text color.
func applyDarkAppearance(_ window: NSWindow) {
    window.appearance = NSAppearance(named: .darkAqua)
}

/// Positions an auxiliary window flush against the left or right edge of the
/// main popover (or the menu bar button if the popover isn't available),
/// top-aligned with it — so Settings/Insights/Turn History visibly sit
/// beside the app instead of replacing or covering it.
func positionWindow(_ window: NSWindow, relativeTo anchorFrame: NSRect?, side: WindowSide) {
    guard let anchorFrame = anchorFrame else {
        window.center()
        return
    }
    // Always resolve some screen — falling through to .first if .main is
    // somehow unavailable — so clamping never silently gets skipped. The
    // menu bar sits at the top-right corner, so the popover (and therefore
    // anchorFrame) is often already hard against the right edge; without
    // this clamp, "open to the right" reliably runs off-screen there.
    let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorFrame) })
        ?? NSScreen.main
        ?? NSScreen.screens.first
    let width = window.frame.width
    let x = screen.map { targetWindowX(windowWidth: width, anchorFrame: anchorFrame, side: side, screenVisibleFrame: $0.visibleFrame) }
        ?? (side == .left ? anchorFrame.minX - width - 14 : anchorFrame.maxX + 14)
    window.setFrameTopLeftPoint(NSPoint(x: x, y: anchorFrame.maxY))

    // The popover stays open (semitransient) and renders at a popover-level
    // window layer above ordinary windows — without this, our window is
    // frontmost among normal windows but still visually buried beneath it.
    window.level = .floating
}

final class UsageMonitor: ObservableObject {
    @Published var lastTurn: TurnUsage?
    @Published var lastTurnPercentImpact: Double?
    @Published var recentTurns: [TurnUsage] = []
    @Published var turnCount: Int = 0
    /// Reference "now" the RECENT TURNS relative-time labels are measured
    /// against. Bumped on every refresh (manual or automatic) so pressing
    /// Refresh re-ages the timestamps as of that moment — SwiftUI memoizes a
    /// row's body and won't recompute relativeTime() unless one of its inputs
    /// changes, so this value must be passed into the row.
    @Published var now: Date = Date()
    @Published var syncState: SyncState = loadSyncState()
    @Published var settings: AppSettings = loadSettings()
    /// Returns the screen-space frame to position auxiliary windows against —
    /// the popover's own frame while it's open, falling back to the menu bar
    /// button. Set once by AppDelegate at launch.
    var anchorFrameProvider: (() -> NSRect?)?
    /// Set by AppDelegate: re-evaluates the ⇧⌘N hotkey after the checkbox changes.
    var onNewClaudeWindowShortcutChanged: (() -> Void)?
    /// The newest usage-limit line Claude Code wrote (see UsageCore/LimitEvents).
    @Published var limitEvent: LimitEvent?
    /// Things new in Claude Code, found in the transcripts.
    @Published var claudeFeatures: [FeatureFinding] = []
    /// Scan queue only.
    private let featureWatcher = FeatureWatcher()

    func markFeaturesSeen() {
        scanQueue.async {
            self.featureWatcher.markAllSeen()
            let all = self.featureWatcher.findings
            DispatchQueue.main.async { self.claudeFeatures = all }
        }
    }

    /// fileOffsets and seenMessageIDs are touched only on scanQueue — all
    /// transcript reading (including the full-history launch scan, which can
    /// be hundreds of MB) happens there so the main thread never blocks on
    /// file I/O. UI state is still mutated on main inside processLine.
    private var fileOffsets: [String: UInt64] = [:]
    private var seenMessageIDs = Set<String>()
    private let scanQueue = DispatchQueue(label: "UsageMonitor.transcriptScan", qos: .utility)
    private var scanInFlight = false  // main-thread only
    private var timer: Timer?
    private var fetchTimer: Timer?

    private let connectController = ConnectWindowController()
    let insightsAnalyzer = InsightsAnalyzer()
    private let insightsWindow = InsightsWindowController()
    private let settingsWindow = SettingsWindowController()
    let turnHistoryAnalyzer = TurnHistoryAnalyzer()
    private let turnHistoryWindow = TurnHistoryWindowController()
    let localServer = LocalUsageServer()

    @Published var statusMessage: String = ""
    @Published var isFetching: Bool = false

    private let projectsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects")

    /// The headline number — the real "five_hour" (session) utilization
    /// percent from claude.ai, not an estimate.
    var estimatedPercent: Double { syncState.sessionPercent ?? 0 }

    var isConnected: Bool { syncState.hasConnectedOnce }

    var phoneURL: String {
        let ip = getLocalIPAddress() ?? "127.0.0.1"
        return "http://\(ip):\(localServer.port)"
    }

    /// Menu bar text, respecting which segments are enabled in Settings.
    /// The pie icon (if enabled) is composed alongside this in MenuBarLabelView.
    var menuBarText: String {
        var segments: [String] = []
        if settings.showPercent {
            segments.append(String(format: "%.0f%%", estimatedPercent))
        }
        if settings.showLastTurn, let impact = lastTurnPercentImpact {
            segments.append(String(format: "+%.2f%% last turn", impact))
        }
        if let limit = activeLimit {
            // Out of usage: say so, in place of the next-session time.
            let resets = limit.resetsAt ?? syncState.sessionResetsAt
            segments.append(resets.map { "Out until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Out of usage")
        } else if settings.showNextSession, let resets = syncState.sessionResetsAt {
            segments.append("New session at \(resets.formatted(date: .omitted, time: .shortened))")
        }
        if segments.isEmpty && !settings.showPieIcon {
            segments.append(String(format: "%.0f%%", estimatedPercent))
        }
        return segments.joined(separator: menuBarSeparator(settings.separatorStyle))
    }

    func persistSettings() { saveSettings(settings) }

    func statusSnapshot() -> [String: Any] {
        var dict: [String: Any] = [
            "percent": estimatedPercent,
            "turnCount": turnCount,
        ]
        if let weekly = syncState.weeklyPercent { dict["weeklyPercent"] = weekly }
        if let turn = lastTurn {
            dict["lastTurnModel"] = turn.model.replacingOccurrences(of: "claude-", with: "")
        }
        if let impact = lastTurnPercentImpact {
            dict["lastTurnImpact"] = impact
        }
        if let last = syncState.lastFetchAt {
            dict["lastScrapeRelative"] = relativeTime(last)
        }
        if let top = insightsAnalyzer.insights.first {
            dict["topInsight"] = top.title
        }
        return dict
    }

    /// Minimum gap between real API calls — this is a single lightweight
    /// JSON request (not a full page render like the old DOM scraper), so
    /// we can afford to call it after every turn with only a short cooldown.
    private let fetchCooldown: TimeInterval = 5
    private var lastFetchTriggerAt: Date = .distantPast

    private var hasStarted = false

    /// Idempotent — safe to call from both the app delegate (guaranteed at
    /// launch) and any leftover view-lifecycle hook without double-starting
    /// timers or the listener.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        // Event-driven: macOS wakes us when a transcript changes (FSEvents), so
        // with Claude idle Usage does no work at all. The first scan resumes from
        // the read positions saved last time; a slow safety-net scan catches
        // anything an event missed.
        scanQueue.async { self.loadOffsets() }
        scheduleScan()
        startWatching()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.scheduleScan()
        }
        // Safety-net background re-check even if no turns happen for a while.
        fetchTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        if isConnected { refreshNow() }

        #if PERSONAL_BUILD
        // The phone dashboard server: personal builds only. It answers on the
        // local network, so a published build must never start it.
        localServer.statusProvider = { [weak self] in self?.statusSnapshot() ?? [:] }
        localServer.start()
        #endif
        insightsAnalyzer.refresh(weeklyPercent: syncState.weeklyPercent, sessionPercent: syncState.sessionPercent, sessionResetsAt: syncState.sessionResetsAt)
    }

    /// Called right after a turn is recorded — fetches real, fresh data
    /// instead of waiting on the fixed timer, throttled by `fetchCooldown`.
    private func fetchAfterTurn() {
        guard isConnected else { return }
        guard Date().timeIntervalSince(lastFetchTriggerAt) >= fetchCooldown else { return }
        lastFetchTriggerAt = Date()
        refreshNow()
    }

    // MARK: Connect flow

    func openConnectWindow() {
        connectController.onDone = { [weak self] in
            self?.statusMessage = "Saving your session…"
            UsageAPI.captureAndPersistCookies { success in
                DispatchQueue.main.async {
                    guard success else {
                        self?.statusMessage = "Didn't see a logged-in session — make sure the page showed you logged in before clicking Done, then try again."
                        return
                    }
                    self?.statusMessage = "Checking for a valid session…"
                    self?.refreshNow()
                }
            }
        }
        connectController.show()
    }

    func openInsights() {
        insightsWindow.show(
            analyzer: insightsAnalyzer, weeklyPercent: syncState.weeklyPercent,
            sessionPercent: syncState.sessionPercent, sessionResetsAt: syncState.sessionResetsAt,
            anchorFrame: anchorFrameProvider?(), side: .left
        )
    }

    func openSettings() {
        settingsWindow.show(monitor: self, anchorFrame: anchorFrameProvider?(), side: .left)
    }

    func openTurnHistory() {
        turnHistoryWindow.show(analyzer: turnHistoryAnalyzer, anchorFrame: anchorFrameProvider?(), side: .left)
    }

    /// Force an immediate real fetch from the actual claude.ai usage API —
    /// no DOM, no selectors, just the same JSON the web app itself reads.
    func refreshNow() {
        isFetching = true
        now = Date()
        UsageAPI.fetchRawUsageJSON { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isFetching = false
                switch result {
                case .failure(let error):
                    self.syncState.lastFetchFailed = true
                    saveSyncState(self.syncState)
                    self.statusMessage = "Auto-sync failed: \(error.localizedDescription)"
                    // Sentinel: the endpoint itself misbehaving for an hour (not a lapsed sign-in, not being offline).
                    let e = error as NSError
                    if e.domain == "UsageAPI", e.code == 5 || (e.code >= 300 && e.code != 401 && e.code != 403) {
                        Sentinel.failing("usage-api-status", detail: e.code == 5 ? "not JSON" : "HTTP \(e.code)")
                    }
                case .success(let json):
                    Sentinel.fine("usage-api-status")
                    self.applyUsageJSON(json)
                }
            }
        }
    }

    private func applyUsageJSON(_ json: [String: Any]) {
        var newSessionPercent: Double?
        var newSessionResets: Date?
        var newWeeklyPercent: Double?
        var newWeeklyResets: Date?
        var newTopModelPercent: Double?
        var newTopModelName: String?

        // Sentinel: the fields the headline number comes from. If they go, the API changed under us.
        let five = json["five_hour"] as? [String: Any], seven = json["seven_day"] as? [String: Any]
        if five?["utilization"] == nil || seven?["utilization"] == nil {
            Sentinel.report("usage-api-shape", detail: "top-level keys: " + json.keys.sorted().joined(separator: ", "))
        }
        if let fiveHour = json["five_hour"] as? [String: Any] {
            newSessionPercent = (fiveHour["utilization"] as? NSNumber)?.doubleValue
            if let s = fiveHour["resets_at"] as? String { newSessionResets = UsageAPI.parseDate(s) }
        }
        if let sevenDay = json["seven_day"] as? [String: Any] {
            newWeeklyPercent = (sevenDay["utilization"] as? NSNumber)?.doubleValue
            if let s = sevenDay["resets_at"] as? String { newWeeklyResets = UsageAPI.parseDate(s) }
        }
        // Model-scoped weekly limit (the top model's own allowance, e.g. Fable).
        if let limits = json["limits"] as? [[String: Any]] {
            for limit in limits where (limit["kind"] as? String) == "weekly_scoped" {
                newTopModelPercent = (limit["percent"] as? NSNumber)?.doubleValue
                if let scope = limit["scope"] as? [String: Any],
                   let model = scope["model"] as? [String: Any] {
                    newTopModelName = model["display_name"] as? String
                }
                break
            }
        }

        guard let sessionPercent = newSessionPercent else {
            syncState.lastFetchFailed = true
            saveSyncState(syncState)
            statusMessage = "Connected, but couldn't find usage numbers in the response — Anthropic may have changed the API shape."
            return
        }

        // Three cases for what the API response tells us:
        let delta = turnPercentImpact(
            previousPercent: syncState.sessionPercent,
            previousResetsAt: syncState.sessionResetsAt,
            newPercent: sessionPercent,
            newResetsAt: newSessionResets
        )
        if let d = delta, d > 0 {
            // API percent genuinely ticked up. Update the calibration factor from
            // observed (API delta / accumulated local cost) and record actual delta.
            if syncState.accumulatedWeightedCost > 0 {
                syncState.calibrationFactor = d / syncState.accumulatedWeightedCost
            }
            syncState.accumulatedWeightedCost = 0
            lastTurnPercentImpact = d
        } else if delta == nil {
            // Session window changed or no previous data. Reset accumulator so
            // calibration restarts from zero for the new window.
            syncState.accumulatedWeightedCost = 0
            lastTurnPercentImpact = nil
        }
        // delta == 0.0: same integer percent as before — API hasn't ticked yet.
        // Leave lastTurnPercentImpact at the calibrated estimate set in processLine.

        syncState.sessionPercent = sessionPercent
        syncState.sessionResetsAt = newSessionResets
        syncState.weeklyPercent = newWeeklyPercent
        syncState.weeklyResetsAt = newWeeklyResets
        syncState.topModelPercent = newTopModelPercent
        syncState.topModelName = newTopModelName
        syncState.lastFetchAt = Date()
        syncState.lastFetchFailed = false
        syncState.hasConnectedOnce = true
        saveSyncState(syncState)
        statusMessage = "Auto-synced from your account."
    }

    // MARK: Watching transcripts without polling

    private var eventStream: FSEventStreamRef?
    private var pendingPaths: Set<String> = []     // main thread
    private var pendingFull = false                 // main thread
    private var seedTurns = false                   // scan queue: first scan after resuming
    private var lastOffsetSave = Date.distantPast   // scan queue
    private var scanTurnCount = 0                   // scan queue: the count that gets saved

    private func startWatching() {
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let me = Unmanaged<UsageMonitor>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []).filter { $0.hasSuffix(".jsonl") }
            if !changed.isEmpty { me.scheduleScan(paths: changed) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes)
        guard let stream = FSEventStreamCreate(nil, callback, &ctx, [projectsDir.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        eventStream = stream
    }

    private static let offsetsURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClaudeUsageMonitor", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("scan-offsets.json")
    }()

    private struct SavedOffsets: Codable { var offsets: [String: UInt64]; var turnCount: Int }

    /// Scan queue. Resume where the last run stopped reading, so a launch reads
    /// only what's new instead of the whole history.
    private func loadOffsets() {
        guard let data = try? Data(contentsOf: Self.offsetsURL),
              let saved = try? JSONDecoder().decode(SavedOffsets.self, from: data) else { return }
        fileOffsets = saved.offsets
        scanTurnCount = saved.turnCount
        seedTurns = true
        DispatchQueue.main.async { self.turnCount = saved.turnCount }
    }

    /// Scan queue.
    func saveOffsets(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastOffsetSave) > 20 else { return }
        lastOffsetSave = Date()
        if let data = try? JSONEncoder().encode(SavedOffsets(offsets: fileOffsets, turnCount: scanTurnCount)) {
            try? data.write(to: Self.offsetsURL, options: .atomic)
        }
    }

    /// Called at quit so the next launch resumes exactly.
    func saveOffsetsNow() {
        scanQueue.sync { saveOffsets(force: true) }
    }

    /// Scan queue. After resuming, fill the recent-turns list from the end of
    /// the newest transcripts, without counting those turns again.
    private func seedRecentTurns(from files: [URL]) {
        let newest = files.sorted {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
            ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }.prefix(6)
        for url in newest {
            guard let h = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? h.close() }
            let end = (try? h.seekToEnd()) ?? 0
            let start = end > 400_000 ? end - 400_000 : 0
            try? h.seek(toOffset: start)
            guard let text = String(data: h.readDataToEndOfFile(), encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").dropFirst(start > 0 ? 1 : 0) {
                processLine(String(line), sessionPath: url.path, seeding: true)
            }
        }
    }

    private func allTranscriptFiles() -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: projectsDir, includingPropertiesForKeys: nil
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "jsonl" }
    }

    /// Hops the scan onto scanQueue. If the previous scan is still running
    /// (the launch full-history read can take a while), the tick is skipped
    /// rather than queued up — fileOffsets make the next one resume exactly
    /// where the last left off.
    /// Main thread. `paths`: just these files (an FSEvents wake-up); nil: list
    /// and read everything (launch, safety net). Requests that arrive while a
    /// scan runs are merged and run straight after, never dropped.
    private func scheduleScan(paths: [String]? = nil) {
        if let paths { pendingPaths.formUnion(paths) } else { pendingFull = true }
        guard !scanInFlight else { return }
        let full = pendingFull, only = pendingPaths
        pendingFull = false; pendingPaths = []
        scanInFlight = true
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            if full { self.scanAndPoll() } else { for p in only { self.tail(URL(fileURLWithPath: p)) }; self.saveOffsets() }
            DispatchQueue.main.async {
                self.scanInFlight = false
                if self.pendingFull || !self.pendingPaths.isEmpty { self.scheduleScan(paths: []) }
            }
        }
    }

    private func scanAndPoll() {
        let files = allTranscriptFiles()
        if seedTurns { seedTurns = false; seedRecentTurns(from: files) }
        for url in files { tail(url) }
        saveOffsets()
        featureWatcher.scanFinished()
        let findings = featureWatcher.findings
        DispatchQueue.main.async { if self.claudeFeatures != findings { self.claudeFeatures = findings } }
    }

    private func tail(_ url: URL) {
        let path = url.path
        guard let fileHandle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? fileHandle.close() }

        let currentOffset = fileOffsets[path] ?? 0
        guard let size = try? fileHandle.seekToEnd(), size > currentOffset else {
            fileOffsets[path] = (try? fileHandle.seekToEnd()) ?? currentOffset
            return
        }
        try? fileHandle.seek(toOffset: currentOffset)
        let newData = fileHandle.readDataToEndOfFile()
        fileOffsets[path] = size

        guard let text = String(data: newData, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            processLine(String(line), sessionPath: path)
        }
    }

    private func processLine(_ line: String, sessionPath: String, seeding: Bool = false) {
        if !seeding { featureWatcher.observe(line) }
        if let event = parseLimitEvent(fromLine: line, sessionPath: sessionPath) {
            DispatchQueue.main.async {
                if self.limitEvent == nil || event.timestamp >= self.limitEvent!.timestamp { self.limitEvent = event }
            }
        }
        guard let turn = parseTurnUsage(fromLine: line, sessionPath: sessionPath) else { return }

        guard !seenMessageIDs.contains(turn.id) else { return }
        seenMessageIDs.insert(turn.id)
        if !seeding { scanTurnCount += 1 }

        DispatchQueue.main.async {
            if !seeding {   // seeded turns were already counted by an earlier run
                self.turnCount += 1
                self.syncState.accumulatedWeightedCost += turn.weightedCost
            }
            self.recentTurns.append(turn)
            self.recentTurns.sort { $0.timestamp > $1.timestamp }
            if self.recentTurns.count > 10 { self.recentTurns = Array(self.recentTurns.prefix(10)) }

            // Only update lastTurn and per-turn impact when this is the chronologically newest turn.
            if self.lastTurn == nil || turn.timestamp >= self.lastTurn!.timestamp {
                self.lastTurn = turn
                if let factor = self.syncState.calibrationFactor, factor > 0, turn.weightedCost > 0 {
                    self.lastTurnPercentImpact = turn.weightedCost * factor
                }
            }
            if !seeding { self.fetchAfterTurn() }
        }
    }
}

// MARK: - Gauge

struct GaugeView: View {
    let percent: Double
    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 14)
            Circle()
                .trim(from: 0, to: percent / 100)
                .stroke(
                    AngularGradient(
                        colors: WheelPalette.colors,
                        center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)
                    ),
                    style: StrokeStyle(lineWidth: 14, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.6, dampingFraction: 0.8), value: percent)
            VStack(spacing: 2) {
                Text(String(format: "%.0f", percent) + "%")
                    .font(.system(size: 38, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                Text("USED")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: 136, height: 136)
        .shadow(color: gaugeColor(for: percent).opacity(0.5), radius: 16)
    }
}

// MARK: - Connect / status panel

func relativeTime(_ date: Date, relativeTo now: Date = Date()) -> String {
    let seconds = Int(now.timeIntervalSince(date))
    if seconds < 5 { return "just now" }
    if seconds < 60 { return "\(seconds)s ago" }
    let minutes = seconds / 60
    if minutes < 60 { return minutes == 1 ? "1 min ago" : "\(minutes) min ago" }
    let hours = minutes / 60
    if hours < 24 { return hours == 1 ? "1 hr ago" : "\(hours) hr ago" }
    let days = hours / 24
    return days == 1 ? "1 day ago" : "\(days) days ago"
}

func durationUntil(_ date: Date) -> String {
    let secs = date.timeIntervalSinceNow
    guard secs > 0 else { return "now" }
    let mins = Int(secs / 60)
    if mins < 1 { return "<1 min" }
    if mins < 60 { return "\(mins) min" }
    let hrs = mins / 60
    let rem = mins % 60
    if rem == 0 { return "\(hrs)h" }
    return "\(hrs)h \(rem)m"
}

struct ConnectPanel: View {
    @ObservedObject var monitor: UsageMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if monitor.isConnected {
                HStack(spacing: 8) {
                    Circle()
                        .fill(monitor.syncState.lastFetchFailed ? Color.accentPink : Color.accentTeal)
                        .frame(width: 8, height: 8)
                    if let last = monitor.syncState.lastFetchAt {
                        Text("Auto-synced \(relativeTime(last))")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        Text("Connected — waiting for first sync")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Button(monitor.isFetching ? "Syncing…" : "Refresh") { monitor.refreshNow() }
                        .font(.system(size: 13, weight: .medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentTeal)
                        .disabled(monitor.isFetching)
                }
                if monitor.syncState.lastFetchFailed {
                    Button("Reconnect") { monitor.openConnectWindow() }
                        .font(.system(size: 13))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentPink)
                }
            } else {
                Text("No automatic source yet")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Button("Connect Claude account") { monitor.openConnectWindow() }
                    .buttonStyle(.borderedProminent)
                    .tint(.accentViolet)
                    .controlSize(.large)
                if !monitor.statusMessage.isEmpty {
                    Text(monitor.statusMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
    }
}

// MARK: - Phone dashboard panel

/// Opens a URL specifically in Chrome (not whatever the system default is) —
/// falls back to the default browser if Chrome isn't installed.
func openInChrome(_ urlString: String) {
    guard let url = URL(string: urlString) else { return }
    guard let chromeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
        NSWorkspace.shared.open(url)
        return
    }
    NSWorkspace.shared.open([url], withApplicationAt: chromeURL, configuration: NSWorkspace.OpenConfiguration())
}

struct PhoneDashboardPanel: View {
    @ObservedObject var monitor: UsageMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("📱 OPEN ON PHONE")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.bottom, 4)
            HStack(spacing: 14) {
                if let qr = generateQRCode(from: monitor.phoneURL) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 76, height: 76)
                        .background(Color.white)
                        .cornerRadius(8)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        openInChrome(monitor.phoneURL)
                    } label: {
                        Text(monitor.phoneURL)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .help("Open in Chrome")
                    Text("scan with your phone camera —")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("same Wi-Fi network required")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
    }
}

// MARK: - Inline turn row (used in main popover)

/// What a turn cost, as a share of the plan. The newest turn uses the live
/// figure when there is one: it may be the real API delta, not an estimate.
func turnImpactText(_ turn: TurnUsage, calibrationFactor: Double?, isLatest: Bool, latestImpact: Double?) -> String? {
    let value: Double?
    if isLatest, let live = latestImpact {
        value = live
    } else if let factor = calibrationFactor, factor > 0, turn.weightedCost > 0 {
        value = turn.weightedCost * factor
    } else {
        value = nil
    }
    guard let v = value else { return nil }
    return v < 0.005 ? "<0.01%" : String(format: "+%.2f%%", v)
}

private struct RecentTurnRow: View {
    let turn: TurnUsage
    let calibrationFactor: Double?
    let isLatest: Bool
    let latestImpact: Double?
    let now: Date

    private var impactText: String? {
        turnImpactText(turn, calibrationFactor: calibrationFactor, isLatest: isLatest, latestImpact: latestImpact)
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(relativeTime(turn.timestamp, relativeTo: now))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.35))
                .frame(width: 64, alignment: .leading)
            Text(turn.model.replacingOccurrences(of: "claude-", with: ""))
                .font(.system(size: 13, weight: isLatest ? .semibold : .regular))
                .foregroundStyle(.white.opacity(isLatest ? 0.9 : 0.55))
                .lineLimit(1)
            Spacer()
            if let text = impactText {
                Text(text)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isLatest ? Color.accentTeal : Color.accentTeal.opacity(0.6))
            } else {
                Text("—")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.2))
            }
        }
    }
}

// MARK: - ★★★★★ × PARADOX lockup (footer mark)

/// The real vector lockup, shipped in the bundle's Resources by build_app.sh
/// and drawn as a template so one colour tints the whole mark. Falls back to
/// the mark as text if the file is ever missing (e.g. a raw `swift run`).
struct ParadoxLockup: View {
    private static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "paradox-lockup", withExtension: "svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }()

    private static let year = Calendar.current.component(.year, from: Date())

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let image = Self.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 26)
                    .foregroundStyle(.white)
            }
            Spacer()
            Text("© \(String(Self.year)) PARADOXICA Ltd. · ★★★★★ × PARADOX™")
                .font(.system(size: 10))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.white.opacity(0.45))
        }
        // The whole mark is the click target, not just its inked pixels.
        .contentShape(Rectangle())
    }
}

// MARK: - Main popover content

struct MenuContentView: View {
    @ObservedObject var monitor: UsageMonitor
    @State private var pulse = false

    var body: some View {
        // The whole popover, wheel included, at the size chosen in Settings.
        ScaledToFit(scale: CGFloat(monitor.settings.textScale)) {
            Group {
                if monitor.settings.layout == .paradox {
                    ParadoxPopover(monitor: monitor)
                } else if monitor.settings.layout == .paradoxCentred {
                    ParadoxPopover(monitor: monitor, variant: .centredStack)
                } else {
                    standardBody
                }
            }
        }
    }

    private var standardBody: some View {
        ZStack {
            AppBackground()

            VStack(alignment: .leading, spacing: 18) {
                // Minimalist keeps only the gauge, three recent turns and the
                // branding, with a cog and Quit in the header. The connect
                // panel still appears when it's needed: not connected yet,
                // or the last sync failed.
                let minimalist = monitor.settings.layout == .minimalist

                HStack {
                    Text("Usage")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    if !minimalist {
                    Button {
                        monitor.openInsights()
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.accentViolet)
                    }
                    .buttonStyle(.plain)
                    .help("Insights & recommendations")
                    Button {
                        monitor.openTurnHistory()
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.accentTeal)
                    }
                    .buttonStyle(.plain)
                    .help("Turn history")
                    }
                    Button {
                        monitor.openSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 16))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help("Settings")
                    if minimalist {
                        Button("Quit") { NSApplication.shared.terminate(nil) }
                            .font(.system(size: 13))
                            .buttonStyle(.plain)
                            .foregroundStyle(.white.opacity(0.6))
                    } else {
                    Circle()
                        .fill(Color.accentTeal)
                        .frame(width: 9, height: 9)
                        .opacity(pulse ? 1 : 0.3)
                        .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: pulse)
                        .onAppear { pulse = true }
                    }
                }

                HStack(spacing: 20) {
                    GaugeView(percent: monitor.estimatedPercent)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Session usage")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                        Text("real number from your Claude account")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.4))
                            .fixedSize(horizontal: false, vertical: true)
                        if let weekly = monitor.syncState.weeklyPercent {
                            Text(String(format: "Weekly: %.0f%%", weekly))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        if let top = monitor.syncState.topModelPercent {
                            Text(String(format: "Top Model: %.0f%%", top))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                                .help("Weekly usage of \(monitor.syncState.topModelName ?? "the top model")'s own allowance")
                        }
                        if let resets = monitor.syncState.sessionResetsAt {
                            Text("New session at \(resets.formatted(date: .omitted, time: .shortened))")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.accentTeal)
                        }
                    }
                }

                if !monitor.recentTurns.isEmpty {
                    Divider().background(Color.white.opacity(0.1))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("RECENT TURNS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))
                        ForEach(Array(monitor.recentTurns.prefix(minimalist ? 3 : 5))) { turn in
                            RecentTurnRow(
                                turn: turn,
                                calibrationFactor: monitor.syncState.calibrationFactor,
                                isLatest: turn.id == monitor.recentTurns.first?.id,
                                latestImpact: monitor.lastTurnPercentImpact,
                                now: monitor.now
                            )
                        }
                    }
                }

                if !minimalist, let predicted = sessionRunOutEstimate(
                    percent: monitor.syncState.sessionPercent,
                    resetsAt: monitor.syncState.sessionResetsAt
                ) {
                    Divider().background(Color.white.opacity(0.1))
                    HStack(spacing: 7) {
                        Image(systemName: "hourglass")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.4))
                        Text("Predicted usage burn at \(predicted.formatted(date: .omitted, time: .shortened)), in \(durationUntil(predicted))")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer()
                    }
                }

                if !minimalist || !monitor.isConnected || monitor.syncState.lastFetchFailed {
                    Divider().background(Color.white.opacity(0.1))
                    ConnectPanel(monitor: monitor)
                }

                if !minimalist {
                    Divider().background(Color.white.opacity(0.1))
                    PhoneDashboardPanel(monitor: monitor)
                }

                if !minimalist {
                Divider().background(Color.white.opacity(0.1))
                HStack {
                    Text("\(monitor.turnCount) turns tracked locally")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.4))
                    Spacer()
                    Button("Quit") { NSApplication.shared.terminate(nil) }
                        .font(.system(size: 13))
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.5))
                }

                #if PERSONAL_BUILD
                Toggle("⇧⌘N  →  New Claude window", isOn: Binding(
                    get: { monitor.settings.newClaudeWindowShortcut },
                    set: { newValue in
                        monitor.settings.newClaudeWindowShortcut = newValue
                        monitor.persistSettings()
                        ClaudeNewWindowShortcut.apply(enabled: newValue)
                        monitor.onNewClaudeWindowShortcutChanged?()
                        if newValue { ClaudeNewWindowShortcut.hasAccessibility(prompt: true) }
                    }
                ))
                .font(.system(size: 13))
                .toggleStyle(.checkbox)
                .foregroundStyle(.white.opacity(0.75))
                .help("Works while Claude is the front app. Needs Usage switched on in System Settings → Privacy & Security → Accessibility.")
                #endif
                }

                Divider().background(Color.white.opacity(0.1))
                Button {
                    NSWorkspace.shared.open(URL(string: "https://paradoxica.co.uk")!)
                } label: {
                    ParadoxLockup()
                }
                .buttonStyle(.plain)
                .help("paradoxica.co.uk")
            }
            .padding(20)
        }
        .frame(width: 400)
    }
}

/// Single shared instance for the app's whole lifetime.
let sharedMonitor = UsageMonitor()

/// Manages the actual NSStatusItem directly instead of going through
/// SwiftUI's `MenuBarExtra`. `MenuBarExtra`'s label is known to be unreliable
/// about re-rendering on `@Published` changes — toggling a Settings checkbox
/// would update the data but not the visible menu bar text/icon until the
/// app restarted. Setting `button.image`/`button.title` imperatively, driven
/// by a direct Combine subscription, updates instantly and unconditionally.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var changeSubscription: AnyCancellable?
    private var turnCountSubscription: AnyCancellable?
    private var pulseTimer: Timer?
    private var outsideClickMonitor: Any?
    private var hotKeyRefE: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?

    func applicationWillTerminate(_ notification: Notification) {
        sharedMonitor.saveOffsetsNow()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if PERSONAL_BUILD
        // `Usage --open-manual` / `--open-feedback`: open that window at launch (for testing resizing).
        #endif
        if CommandLine.arguments.contains("--open-manual") { DispatchQueue.main.async { FeedbackManualWindows.shared.openManual() } }
        let launchedAt = Date()
        if CommandLine.arguments.contains("--cycle-looks") {      // test: change look and icon like rapid clicking
            var n = 0
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { t in
                if n == 0, Date().timeIntervalSince(launchedAt) < 50 { return }   // after the launch scan
                n += 1
                let looks = MenuBarLook.allCases
                sharedMonitor.settings.menuBarLook = looks[n % looks.count]
                sharedMonitor.settings.menuIcon = [MenuIcon.pie, .ring, .off][n % 3]
                if n >= 20 { t.invalidate() }
            }
        }
        if CommandLine.arguments.contains("--open-settings") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { sharedMonitor.openSettings() } }
        if CommandLine.arguments.contains("--open-feedback") { DispatchQueue.main.async { FeedbackManualWindows.shared.openFeedback() } }
        sharedMonitor.start()

        // Launch automatically at login from now on. Idempotent — registering
        // when already registered is a harmless no-op.
        if SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageLeft
            button.target = self
            button.action = #selector(toggle)
        }
        statusItem = item

        let hosting = NSHostingController(rootView: MenuContentView(monitor: sharedMonitor))
        hosting.sizingOptions = [.preferredContentSize]
        let pop = NSPopover()
        // .transient closes the popover the instant any other window becomes
        // key — including our own Settings/Insights/Turn History windows.
        // .semitransient only closes on app deactivation or a click truly
        // outside the app, so opening an auxiliary window leaves it open.
        pop.behavior = .semitransient
        pop.contentSize = NSSize(width: 400, height: 700)
        pop.contentViewController = hosting
        pop.appearance = NSAppearance(named: .darkAqua)
        popover = pop

        // .semitransient alone leaves the popover open when clicking other
        // apps/desktop in some configurations, requiring Esc. A global click
        // monitor only fires for clicks outside our own app's windows — so
        // it closes the popover on any outside click while leaving our own
        // Settings/Insights/Turn History windows free to keep it open.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.popover.isShown else { return }
            self.popover.close()
        }

        sharedMonitor.anchorFrameProvider = { [weak self] in
            guard let self = self else { return nil }
            if self.popover.isShown, let popoverWindow = self.popover.contentViewController?.view.window {
                return popoverWindow.frame
            }
            if let button = self.statusItem.button, let buttonWindow = button.window {
                return buttonWindow.convertToScreen(button.frame)
            }
            return nil
        }

        refresh()

        // objectWillChange fires before the new value is actually stored, so
        // defer the read by one runloop tick to pick up the settled value.
        changeSubscription = sharedMonitor.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }

        // Pulse the menu bar button whenever a new turn is detected.
        turnCountSubscription = sharedMonitor.$turnCount
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pulseMenuBar() }

        registerToggleHotKey()

        #if PERSONAL_BUILD
        // ⇧⌘N for a new Claude window: Labern's own Mac only, never in a
        // published build (it drives another app through Accessibility and
        // writes Claude's preferences, which the App Store sandbox forbids).
        ClaudeNewWindowShortcut.apply(enabled: sharedMonitor.settings.newClaudeWindowShortcut)
        sharedMonitor.onNewClaudeWindowShortcutChanged = { [weak self] in self?.syncNewClaudeWindowHotKey() }
        syncNewClaudeWindowHotKey()
        #endif
        // No Accessibility prompt at launch: it reappeared on every relaunch
        // until granted. macOS asks once, when ⇧⌘N is first used or switched on.
    }

    /// Registers a system-wide ⌘E that toggles the popover, regardless of
    /// which app is frontmost. Uses Carbon's RegisterEventHotKey (no
    /// Accessibility permission required, unlike a CGEventTap) and routes the
    /// press through the same `toggle()` the menu bar button uses.
    private func registerToggleHotKey() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        // The C callback can't capture self, so pass it through userData.
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData = userData else { return noErr }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                // One handler serves every hotkey; the id says which fired.
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
                )
                let id = hotKeyID.id
                DispatchQueue.main.async {
                    #if PERSONAL_BUILD
                    if id == AppDelegate.newClaudeWindowHotKeyID {
                        ClaudeNewWindowShortcut.openNewWindow()
                        return
                    }
                    #endif
                    delegate.toggle()
                }
                return noErr
            },
            1, &eventSpec,
            Unmanaged.passUnretained(self).toOpaque(),
            &hotKeyHandlerRef
        )
        RegisterEventHotKey(
            UInt32(kVK_ANSI_E), UInt32(cmdKey),
            EventHotKeyID(signature: 0x43554D4F /* 'CUMO' */, id: 1),
            GetApplicationEventTarget(), 0, &hotKeyRefE
        )
    }

    // MARK: ⇧⌘N → new Claude window (personal builds only)

    static let newClaudeWindowHotKeyID: UInt32 = 2
    #if PERSONAL_BUILD
    private var hotKeyRefN: EventHotKeyRef?
    private var frontAppObserver: NSObjectProtocol?

    /// ⇧⌘N belongs to Usage only while Claude is the frontmost app, so every
    /// other app keeps its own ⇧⌘N (Chrome's incognito, Finder's new folder).
    /// A registered hotkey is taken before the frontmost app sees the key,
    /// which is what stops Claude's own "New incognito chat" from firing.
    func syncNewClaudeWindowHotKey() {
        if frontAppObserver == nil {
            frontAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.syncNewClaudeWindowHotKey() }
        }
        ClaudeNewWindowShortcut.noteUserMoves()
        let claudeIsFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            == (ClaudeNewWindowShortcut.claudeBundleID as String)
        let wanted = sharedMonitor.settings.newClaudeWindowShortcut && claudeIsFront
        if wanted, hotKeyRefN == nil {
            RegisterEventHotKey(
                UInt32(kVK_ANSI_N), UInt32(cmdKey | shiftKey),
                EventHotKeyID(signature: 0x43554D4F /* 'CUMO' */, id: Self.newClaudeWindowHotKeyID),
                GetApplicationEventTarget(), 0, &hotKeyRefN
            )
        } else if !wanted, let ref = hotKeyRefN {
            UnregisterEventHotKey(ref)
            hotKeyRefN = nil
        }
    }
    #endif

    private func refresh() {
        guard let button = statusItem.button else { return }
        let settings = sharedMonitor.settings
        let showIcon = settings.showPieIcon
        if settings.menuBarLook != .classic {
            let content = MenuBarContent.make(look: settings.menuBarLook, settings: settings,
                                              percent: sharedMonitor.estimatedPercent,
                                              resetsAt: sharedMonitor.syncState.sessionResetsAt, classicTitle: "",
                                              menuBarText: sharedMonitor.menuBarText)
            button.image = content.image(percent: sharedMonitor.estimatedPercent)
            button.attributedTitle = content.attributedTitle
            return
        }
        button.image = !showIcon ? nil : settings.useRing
            ? renderRingImage(percent: sharedMonitor.estimatedPercent)
            : renderPieIconImage(percent: sharedMonitor.estimatedPercent, trailingGap: 1)
        button.title = showIcon
            ? menuBarSeparator(settings.separatorStyle) + sharedMonitor.menuBarText
            : sharedMonitor.menuBarText
    }

    private func pulseMenuBar() {
        pulseTimer?.invalidate()
        var elapsed = 0.0
        let interval = 1.0 / 24.0
        let duration = 0.55
        let percent = sharedMonitor.estimatedPercent

        pulseTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
            guard let self = self, let button = self.statusItem?.button else {
                timer.invalidate(); return
            }
            elapsed += interval
            if elapsed >= duration {
                timer.invalidate(); self.pulseTimer = nil; self.refresh(); return
            }
            // Ease-out: fast spin at start, slows as it completes one revolution
            let t = elapsed / duration
            let eased = 1 - pow(1 - t, 2)
            let rotation = CGFloat(eased * 360)
            button.image = renderPieIconImage(percent: percent, trailingGap: 1, rotationOffset: rotation)
        }
    }

    @objc func toggle() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.close()
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// Plain AppKit entry point. All real UI is driven by AppDelegate's
/// NSStatusItem/NSPopover, so there is no SwiftUI `App`/`Scene`: the
/// placeholder `Settings { EmptyView() }` scene one used to need shows up as
/// an empty 900×450 "Usage Settings" window at every launch on current macOS.
@main
enum UsageMain {
    private static let delegate = AppDelegate()

    @MainActor
    static func main() {
        let app = NSApplication.shared
        // `Usage --render <folder>` writes the ★★★★★ × PARADOX layouts as PNGs
        // from the real views, with sample figures, and exits.
        if let i = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > i + 1 {
            renderParadoxMockups(to: CommandLine.arguments[i + 1])
            return
        }
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
