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
    var topModelResetsAt: Date?
    var lastFetchAt: Date?
    var lastFetchFailed: Bool = false
    var hasConnectedOnce: Bool = false
    /// The user's plan (Ultra, Max, Pro…), from claude.ai's organisation record.
    var plan: ClaudePlan?
    var planFetchedAt: Date?
    /// Whether the last usage response carried a five-hour session at all.
    var sessionLimitPresent: Bool?
    /// Learned ratio: (API % delta) / (sum of turn weightedCosts since last delta).
    /// nil until the API has ticked at least once while the app was running.
    var calibrationFactor: Double?
    /// Running sum of turn weightedCosts since the last observed API tick.
    /// Persisted so a relaunch doesn't reset mid-window accumulation.
    var accumulatedWeightedCost: Double = 0
    /// Plans without a session: the week to a tenth of a percent, the same ratio
    /// learned against the week, claude.ai's split of the week at the last rise,
    /// and the work done outside this Mac's transcripts (ElsewhereUse.swift).
    var weeklyPrecise: Double?
    /// The session and the top model as finely as claude.ai gives them (Settings › Decimals).
    var sessionPrecise: Double?
    var topModelPrecise: Double?
    var weeklyFactor: Double?
    var weekShares: [WeekShare]?
    var elsewhere: [ElsewhereUse]?
    /// The same for plans with a session: use outside this Mac's Claude Code (app, web,
    /// phone), read from the session's percentage (ElsewhereUsage.swift).
    var sessionElsewhere: ElsewhereUsage?
    /// Where the burn prediction paces from when a limit was reset part-way through its
    /// window (a Reset Token): the moment it fell and what it fell to (Pace.swift).
    var weekBaseline: PaceBaseline?
    var sessionBaseline: PaceBaseline?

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
    /// Limit resets left (claude.ai's "Limit resets · N available"); nil until read.
    @Published var limitResets: LimitResets?
    /// Usage credits (claude.ai's `spend`); nil until read.
    @Published var credits: UsageCredits?
    /// API credits (the Console's balance), read only while Settings › API Credits is on.
    @Published var apiCredits: UsageCredits?
    @Published var apiCreditsFailure: APICreditsAPI.Failure?
    var apiCreditsCheckedAt: Date?
    let apiConnectController = ConnectWindowController(
        startURL: APICreditsAPI.signInURL, title: "Sign in to the Claude Console",
        prompt: "Sign in to the Claude Console, then click Done. No need to navigate anywhere else.")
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
    /// The newest usage-limit line Claude Code wrote (see UsageCore/LimitEvents).
    @Published var limitEvent: LimitEvent?

    /// fileOffsets and seenMessageIDs are touched only on scanQueue — all
    /// transcript reading (including the full-history launch scan, which can
    /// be hundreds of MB) happens there so the main thread never blocks on
    /// file I/O. UI state is still mutated on main, from read(_:from:).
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
    #if PERSONAL_BUILD
    let localServer = LocalUsageServer()   // the phone dashboard: Labern's own build only
    #endif

    @Published var statusMessage: String = ""
    /// What the menu bar shows and the room it has, for /api/status. Not published: it changes during a refresh.
    var menuBarReport: [String: Any] = [:]
    @Published var isFetching: Bool = false

    private let projectsDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/projects")

    /// The headline number — the real "five_hour" (session) utilization
    /// percent from claude.ai, not an estimate.
    /// The session's figure; 0 once its window has ended, without waiting for the next fetch.
    var estimatedPercent: Double {
        if weeklyExhausted { return 100 }
        if !hasSession {
            if let resets = syncState.weeklyResetsAt, resets <= Date() { return 0 }
            return syncState.weeklyPercent ?? 0
        }
        if let resets = syncState.sessionResetsAt, resets <= Date() { return 0 }
        return syncState.sessionPercent ?? 0
    }

    /// A figure as Settings › Decimals asks for it. A reset (0) or spent (100) allowance stays whole.
    func shownPercent(_ whole: Double, precise: Double?) -> Double {
        guard settings.showDecimals, whole > 0, whole < 100, let precise else { return whole }
        return min(precise, 99.9)       // never rounds to "100.0%" while something is left
    }

    /// The headline number as shown.
    var headlinePercent: Double {
        shownPercent(estimatedPercent, precise: hasSession ? syncState.sessionPrecise : syncState.weeklyPrecise)
    }

    /// Does this plan have a five-hour session? Ultra doesn't; nor does any
    /// plan whose usage response stops carrying one. Unknown counts as yes.
    var hasSession: Bool {
        syncState.plan?.hasSessionLimit != false && syncState.sessionLimitPresent != false
    }

    /// The weekly limit is used up and hasn't reset yet. Then the headline is
    /// when it resets, never a 0% that would read as "nothing used".
    var weeklyExhausted: Bool {
        guard let weekly = syncState.weeklyPercent, weekly >= 100,
              let resets = syncState.weeklyResetsAt else { return false }
        return resets > Date()
    }

    /// claude.ai says the five-hour session is used up, whether or not Claude Code has said so.
    var sessionExhausted: Bool {
        guard hasSession, let percent = syncState.sessionPercent, percent >= 100,
              let resets = syncState.sessionResetsAt else { return false }
        return resets > Date()
    }

    /// The top model's own weekly allowance (Fable) is used up. Other models still work,
    /// so this is a line of its own, not the out-of-usage bar.
    var topModelExhausted: Bool {
        guard let percent = syncState.topModelPercent, percent >= 100 else { return false }
        return syncState.topModelResetsAt.map { $0 > Date() } ?? true
    }

    /// When the spent top-model allowance comes back ("Mon 11:00"); "" if claude.ai didn't say.
    var topModelOutText: String? {
        guard topModelExhausted else { return nil }
        return syncState.topModelResetsAt.map { resetMomentText($0) } ?? ""
    }

    /// "Mon 11:00" (or just "11:00" when it's today).
    var weeklyResetText: String? {
        syncState.weeklyResetsAt.map { resetMomentText($0) }
    }

    /// When the limit the wheel shows runs out at the pace so far: the week's on a plan
    /// without sessions, the session's otherwise. Paced from the last reset within the
    /// window, if there was one, not from a start the figure no longer counts from.
    var burnAt: Date? {
        hasSession
            ? burnEstimate(percent: syncState.sessionPercent, resetsAt: syncState.sessionResetsAt,
                           windowLength: 5 * 3600, baseline: syncState.sessionBaseline)
            : burnEstimate(percent: syncState.weeklyPrecise ?? syncState.weeklyPercent,
                           resetsAt: syncState.weeklyResetsAt,
                           windowLength: 7 * 86_400, baseline: syncState.weekBaseline)
    }

    var isConnected: Bool { syncState.hasConnectedOnce }

    #if PERSONAL_BUILD
    var phoneURL: String {
        let ip = getLocalIPAddress() ?? "127.0.0.1"
        return "http://\(ip):\(localServer.port)"
    }
    #endif

    /// Menu bar text, respecting which segments are enabled in Settings.
    /// The pie icon (if enabled) is composed alongside this in MenuBarLabelView.
    /// Exactly what the switches turn on, always in the same words.
    var menuBarText: String {
        var segments: [String] = []
        if weeklyExhausted {
            // Out for the week: the reset is the only figure that means anything.
            segments.append(weeklyResetText.map { "Resets \($0)" } ?? "Out for the week")
            return segments.joined(separator: menuBarSeparator(settings.separatorStyle))
        }
        if settings.showPercent {
            segments.append(menuBarFigure)
        }
        if settings.showLastTurn, let impact = lastTurnPercentImpact {
            segments.append(String(format: "+%.2f%% last turn", impact))
        }
        if settings.showNextSession, activeLimit != nil || sessionExhausted {
            // Out of usage: say so, in place of the next-session time.
            let resets = activeLimit?.resetsAt ?? (hasSession ? syncState.sessionResetsAt : syncState.weeklyResetsAt)
            segments.append(resets.map { "Out until \(resetMomentText($0))" } ?? "Out of usage")
        } else if settings.showNextSession, !hasSession, let week = weeklyResetText {
            segments.append("Resets \(week)")
        } else if settings.showNextSession, let resets = syncState.sessionResetsAt {
            segments.append("New session at \(clockText(resets))")
        }
        if settings.showModelUsage, topModelExhausted, let name = syncState.topModelName {
            // Fable's own week is spent: worth knowing before you pick it.
            let until = topModelOutText ?? ""
            segments.append(until.isEmpty ? "\(name) out" : "\(name) out until \(until)")
        }
        if segments.isEmpty && !settings.showPieIcon {
            segments.append(menuBarFigure)
        }
        return segments.joined(separator: menuBarSeparator(settings.separatorStyle))
    }

    /// "75%"; on Ultra, which has no five-hour session, "[Ultra] 75%": the figure is the week's.
    private var menuBarFigure: String {
        let figure = percentText(headlinePercent, decimals: settings.showDecimals)
        return !hasSession && syncState.plan?.name == "Ultra" ? ultraTag + figure : figure
    }

    func persistSettings() { saveSettings(settings) }

    #if PERSONAL_BUILD
    func statusSnapshot() -> [String: Any] {
        var dict: [String: Any] = [
            "percent": estimatedPercent,
            "turnCount": turnCount,
            "hasSession": hasSession,
            "menuBar": menuBarReport,
            "build": Bundle.main.object(forInfoDictionaryKey: "UsageCommit") as? String ?? "unknown",
        ]
        var elsewhere: [String] = []
        for use in syncState.elsewhere ?? [] {
            let percent = String(format: "%.2f", use.percent)
            elsewhere.append("\(use.name) +\(percent)%, \(relativeTime(use.timestamp))")
        }
        dict["elsewhere"] = elsewhere
        // Whether the API Credits row works, never the amount: this answers on the local network.
        dict["apiCredits"] = !settings.showAPICredits ? "off"
            : apiCreditsFailure.map { "\($0)" } ?? (apiCredits == nil ? "waiting" : "ok")
        if let plan = syncState.plan { dict["plan"] = plan.name }
        if weeklyExhausted, let week = weeklyResetText { dict["weeklyResets"] = week }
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
    #endif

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
        adoptLoggedWeekReset()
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
        refreshAPICredits()
        UsageAPI.fetchRawUsageJSON { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isFetching = false
                switch result {
                case .failure(let error):
                    FetchLog.append(["ok": false, "error": error.localizedDescription])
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
                    self.refreshPlanIfDue()
                }
            }
        }
    }

    /// A week that was reset before this was being watched for: the fetch log shows when
    /// the figure fell, so the burn prediction is right from the first launch, not from
    /// the next reset.
    private func adoptLoggedWeekReset() {
        guard !hasSession, let resetsAt = syncState.weeklyResetsAt, resetsAt > Date() else { return }
        if let known = syncState.weekBaseline, sameWindow(known.windowEndsAt, resetsAt) { return }
        guard let drop = lastDrop(in: FetchLog.weeklyReadings(), since: resetsAt.addingTimeInterval(-7 * 86_400))
        else { return }
        syncState.weekBaseline = PaceBaseline(at: drop.at, percent: drop.percent, windowEndsAt: resetsAt)
        saveSyncState(syncState)
    }

    /// The plan changes rarely: read it at most every ten minutes.
    private func refreshPlanIfDue() {
        if let at = syncState.planFetchedAt, Date().timeIntervalSince(at) < 600 { return }
        UsageAPI.fetchOrganizationJSON { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.syncState.planFetchedAt = Date()
                if case .success(let org) = result {
                    if let plan = parsePlan(organization: org) {
                        if plan != self.syncState.plan {
                            FetchLog.append(["ok": true, "plan": plan.name, "tier": plan.tier])
                        }
                        self.syncState.plan = plan
                        Sentinel.fine("usage-api-plan")
                    } else {
                        Sentinel.report("usage-api-plan", detail: "no recognisable plan in rate_limit_tier \(org["rate_limit_tier"] ?? "nil")")
                    }
                }
                saveSyncState(self.syncState)
            }
        }
    }

    /// The week went up: how much was this Mac's own turns, and how much was chats,
    /// cloud sessions or the phone? Called before the new figures are stored.
    private func noteWeeklyRise(_ json: [String: Any], weekly: Double, resets: Date?) {
        let precise = preciseWeeklyPercent(json) ?? weekly
        let shares = parseWeekShares(json)
        let rise = turnPercentImpact(previousPercent: syncState.weeklyPrecise, previousResetsAt: syncState.weeklyResetsAt,
                                     newPercent: precise, newResetsAt: resets)
        syncState.weeklyPrecise = precise
        guard let rise else {   // a new week, or the first reading: nothing to compare with
            syncState.weekShares = shares
            syncState.accumulatedWeightedCost = 0
            return
        }
        guard rise > 0.001 else { return }
        let local = syncState.accumulatedWeightedCost
        if let percent = elsewherePercent(rise: rise, localCost: local, factor: syncState.weeklyFactor) {
            let name = elsewhereName(previous: syncState.weekShares ?? [], current: shares, hadLocalTurns: local > 0)
            syncState.elsewhere = addingElsewhere(percent, name: name, at: Date(), to: syncState.elsewhere ?? [])
        }
        syncState.weeklyFactor = learnedWeeklyFactor(previous: syncState.weeklyFactor, rise: rise, localCost: local)
        syncState.weekShares = shares
        syncState.accumulatedWeightedCost = 0
    }

    /// What one unit of local cost is worth, against the limit the headline shows.
    var impactFactor: Double? {
        hasSession ? syncState.calibrationFactor : (syncState.weeklyFactor ?? syncState.calibrationFactor)
    }

    private func applyUsageJSON(_ json: [String: Any]) {
        var newSessionPercent: Double?
        var newSessionResets: Date?
        var newWeeklyPercent: Double?
        var newWeeklyResets: Date?
        var newTopModelPercent: Double?
        var newTopModelPrecise: Double?
        var newTopModelName: String?
        var newTopModelResets: Date?

        // Sentinel: the fields the headline number comes from. If they go, the API changed under us.
        let five = json["five_hour"] as? [String: Any], seven = json["seven_day"] as? [String: Any]
        // No five-hour block is a plan without sessions (Ultra), not a broken API.
        if seven?["utilization"] == nil || (five?["utilization"] == nil && usageHasSession(json)) {
            Sentinel.report("usage-api-shape", detail: "top-level keys: " + json.keys.sorted().joined(separator: ", "))
        }
        if let fiveHour = json["five_hour"] as? [String: Any] {
            newSessionPercent = usedPercent(fiveHour)
            if let s = fiveHour["resets_at"] as? String { newSessionResets = UsageAPI.parseDate(s) }
        }
        if let sevenDay = json["seven_day"] as? [String: Any] {
            newWeeklyPercent = usedPercent(sevenDay)
            if let s = sevenDay["resets_at"] as? String { newWeeklyResets = UsageAPI.parseDate(s) }
        }
        FetchLog.append(["ok": true,
                         "session": five?["utilization"] ?? NSNull(), "precise": five?["utilization_precise"] ?? NSNull(),
                         "resets": five?["resets_at"] ?? NSNull(), "weekly": seven?["utilization"] ?? NSNull()])
        limitResets = parseLimitResets(json)
        credits = parseUsageCredits(json)
        if json["cedar_ember"] == nil { Sentinel.report("usage-api-resets", detail: "no cedar_ember block: limit resets can't be shown") }

        // Model-scoped weekly limit (the top model's own allowance, e.g. Fable).
        if let limits = json["limits"] as? [[String: Any]] {
            for limit in limits where (limit["kind"] as? String) == "weekly_scoped" {
                newTopModelPercent = usedPercent(limit, whole: "percent", precise: "percent_precise")
                newTopModelPrecise = (limit["percent_precise"] as? NSNumber)?.doubleValue
                if let r = limit["resets_at"] as? String { newTopModelResets = UsageAPI.parseDate(r) }
                if let scope = limit["scope"] as? [String: Any],
                   let model = scope["model"] as? [String: Any] {
                    newTopModelName = model["display_name"] as? String
                }
                break
            }
        }

        syncState.sessionLimitPresent = usageHasSession(json)
        // Every usage response carries the plan's tier: a change of plan shows within
        // a minute, and the organisation record is read again at once to confirm it.
        if let stamped = parsePlan(usage: json), stamped.name != syncState.plan?.name {
            if syncState.plan != nil { FetchLog.append(["ok": true, "plan": stamped.name, "tier": stamped.tier, "from": "usage"]) }
            syncState.plan = stamped
            syncState.planFetchedAt = nil
        }

        // A plan without a session (Ultra) has only the week to show.
        if newSessionPercent == nil, !hasSession, let weekly = newWeeklyPercent {
            syncState.weekBaseline = paceBaseline(
                syncState.weekBaseline,
                previousPercent: syncState.weeklyPrecise ?? syncState.weeklyPercent,
                previousWindowEndsAt: syncState.weeklyResetsAt,
                percent: preciseWeeklyPercent(json) ?? weekly, windowEndsAt: newWeeklyResets)
            noteWeeklyRise(json, weekly: weekly, resets: newWeeklyResets)
            syncState.sessionPercent = nil
            syncState.sessionResetsAt = nil
            syncState.weeklyPercent = weekly
            syncState.weeklyResetsAt = newWeeklyResets
            syncState.topModelPercent = newTopModelPercent
            syncState.topModelPrecise = newTopModelPrecise
            syncState.topModelName = newTopModelName
            syncState.topModelResetsAt = newTopModelResets
            syncState.lastFetchAt = Date()
            syncState.lastFetchFailed = false
            syncState.hasConnectedOnce = true
            saveSyncState(syncState)
            statusMessage = "Auto-synced from your account."
            return
        }

        guard let sessionPercent = newSessionPercent else {
            syncState.lastFetchFailed = true
            saveSyncState(syncState)
            statusMessage = "Connected, but couldn't find usage numbers in the response — Anthropic may have changed the API shape."
            return
        }

        syncState.sessionBaseline = paceBaseline(
            syncState.sessionBaseline,
            previousPercent: syncState.sessionPercent, previousWindowEndsAt: syncState.sessionResetsAt,
            percent: sessionPercent, windowEndsAt: newSessionResets)

        // Three cases for what the API response tells us:
        let delta = turnPercentImpact(
            previousPercent: syncState.sessionPercent,
            previousResetsAt: syncState.sessionResetsAt,
            newPercent: sessionPercent,
            newResetsAt: newSessionResets
        )
        // A rise with no recent Claude Code turn came from the Claude app, the web or
        // a phone: it gets its own row, and must not be credited to (or calibrated
        // against) the last Claude Code turn, however many hours old that is.
        let fetchedAt = Date()
        let isLocal = ElsewhereUsage.isLocal(turnAt: lastTurn?.timestamp, now: fetchedAt)
        var elsewhere = syncState.sessionElsewhere ?? ElsewhereUsage()
        elsewhere.observe(percent: sessionPercent, resetsAt: newSessionResets,
                          localTurnAt: lastTurn?.timestamp, now: fetchedAt)
        syncState.sessionElsewhere = elsewhere

        if let d = delta, d > 0, isLocal {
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
        // Leave lastTurnPercentImpact at the calibrated estimate set in read(_:from:).

        syncState.sessionPercent = sessionPercent
        syncState.sessionPrecise = (five?["utilization_precise"] as? NSNumber)?.doubleValue
        syncState.weeklyPrecise = preciseWeeklyPercent(json)
        syncState.topModelPrecise = newTopModelPrecise
        syncState.sessionResetsAt = newSessionResets
        syncState.weeklyPercent = newWeeklyPercent
        syncState.weeklyResetsAt = newWeeklyResets
        syncState.topModelPercent = newTopModelPercent
        syncState.topModelName = newTopModelName
        syncState.topModelResetsAt = newTopModelResets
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
            guard let mapped = JSONL.mapped(url) else { continue }
            // Only what was read last time (up to the saved offset): turns written while
            // Usage was closed are left for tail() to count, not marked seen here.
            let bound = Int(min(fileOffsets[url.path] ?? 0, UInt64(mapped.count)))
            guard bound > 0 else { continue }
            let data = mapped.prefix(bound)
            // The last 400 KB is plenty for ten recent turns. Skip the first, cut-off line.
            var start = max(0, data.count - 400_000)
            if start > 0, let nl = data[start...].firstIndex(of: 0x0A) { start = nl + 1 }
            read(data, from: start, sessionPath: url.path, seeding: true)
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
    }

    private func tail(_ url: URL) {
        let path = url.path
        guard let data = JSONL.mapped(url) else { return }
        let size = UInt64(data.count)
        var offset = fileOffsets[path] ?? 0
        if offset > size { offset = 0 }            // replaced or truncated: read it afresh
        guard size > offset else { return }
        let consumed = read(data, from: Int(offset), sessionPath: path, seeding: false)
        fileOffsets[path] = offset + UInt64(consumed)   // a half-written last line waits for the next read
    }

    /// Scan queue. Reads every complete line from `start`, then hands the new
    /// turns to the main thread in one go (not one hop and re-sort per turn).
    @discardableResult
    private func read(_ data: Data, from start: Int, sessionPath: String, seeding: Bool) -> Int {
        var turns: [TurnUsage] = []
        var limit: LimitEvent?
        let consumed = JSONL.forEachLine(in: data, from: start) { line in
            if let event = parseLimitEvent(fromBytes: line, sessionPath: sessionPath),
               limitScope(event.limitType) != .model,       // Fable's own allowance: never hides or replaces an account limit
               limit == nil || event.timestamp >= limit!.timestamp { limit = event }
            if let turn = parseTurnUsage(fromBytes: line, sessionPath: sessionPath),
               turn.model != "<synthetic>",                 // Claude Code's zero-token system lines, not turns
               !seenMessageIDs.contains(turn.id) {
                seenMessageIDs.insert(turn.id)
                turns.append(turn)
            }
        }
        if !seeding { scanTurnCount += turns.count }
        guard !turns.isEmpty || limit != nil else { return consumed }

        DispatchQueue.main.async {
            if let event = limit, self.limitEvent == nil || event.timestamp >= self.limitEvent!.timestamp {
                self.limitEvent = event
            }
            guard !turns.isEmpty else { return }
            if !seeding {   // seeded turns were already counted by an earlier run
                self.turnCount += turns.count
                self.syncState.accumulatedWeightedCost += turns.reduce(0) { $0 + $1.weightedCost }
            }
            self.recentTurns = Array((self.recentTurns + turns).sorted { $0.timestamp > $1.timestamp }.prefix(10))

            // Only update lastTurn and per-turn impact when this is the chronologically newest turn.
            if let newest = turns.max(by: { $0.timestamp < $1.timestamp }),
               self.lastTurn == nil || newest.timestamp >= self.lastTurn!.timestamp {
                self.lastTurn = newest
                if let factor = self.impactFactor, factor > 0, newest.weightedCost > 0 {
                    self.lastTurnPercentImpact = newest.weightedCost * factor
                }
            }
            if !seeding { self.fetchAfterTurn() }
        }
        return consumed
    }
}

// MARK: - Gauge

struct GaugeView: View {
    let percent: Double
    var decimals = false
    /// When set, the wheel says this instead of the percentage: the week's
    /// reset time once the weekly limit is used up ("Mon 11:00").
    var resets: String? = nil
    var label: String = "USED"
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
                if let resets {
                    Text(resets)
                        .font(.system(size: 25, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 18)
                } else {
                    Text(percentText(percent, decimals: decimals))
                        .font(.system(size: decimals ? 30 : 38, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                }
                Text(resets != nil ? "RESETS" : label)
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
    if hrs >= 24 {   // a weekly reset: days and hours, not "137h 20m"
        let days = hrs / 24, h = hrs % 24
        return h == 0 ? "\(days)d" : "\(days)d \(h)h"
    }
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

#if PERSONAL_BUILD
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
#endif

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

    /// Legacy's burn line. A session's shows only while it falls before the reset, as it
    /// always has; on a plan without sessions it is the week's.
    private var legacyBurn: Date? {
        guard !monitor.weeklyExhausted, let at = monitor.burnAt else { return nil }
        if monitor.hasSession, let resets = monitor.syncState.sessionResetsAt, at >= resets { return nil }
        return at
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
                    GaugeView(percent: monitor.headlinePercent, decimals: monitor.settings.showDecimals)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(monitor.hasSession ? "Session usage" : "Weekly usage")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                        Text("real number from your Claude account")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.4))
                            .fixedSize(horizontal: false, vertical: true)
                        // On a plan without sessions the wheel is the week: no second copy of it.
                        if monitor.hasSession, let weekly = monitor.syncState.weeklyPercent {
                            Text("Weekly: " + percentText(monitor.shownPercent(weekly, precise: monitor.syncState.weeklyPrecise), decimals: monitor.settings.showDecimals))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        if let top = monitor.syncState.topModelPercent {
                            Text("Top Model: " + percentText(monitor.shownPercent(top, precise: monitor.syncState.topModelPrecise), decimals: monitor.settings.showDecimals))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                                .help("Weekly usage of \(monitor.syncState.topModelName ?? "the top model")'s own allowance")
                        }
                        if monitor.hasSession, let resets = monitor.syncState.sessionResetsAt {
                            Text("New session at \(clockText(resets))")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.accentTeal)
                        } else if !monitor.hasSession, let resets = monitor.weeklyResetText {
                            Text("Resets \(resets)")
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
                                calibrationFactor: monitor.impactFactor,
                                isLatest: turn.id == monitor.recentTurns.first?.id,
                                latestImpact: monitor.lastTurnPercentImpact,
                                now: monitor.now
                            )
                        }
                    }
                }

                if !minimalist, let predicted = legacyBurn {
                    Divider().background(Color.white.opacity(0.1))
                    HStack(spacing: 7) {
                        Image(systemName: "hourglass")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.4))
                        Text("Predicted usage burn at \(burnMomentText(predicted)), in \(durationUntil(predicted))")
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.75))
                        Spacer()
                    }
                }

                if !minimalist || !monitor.isConnected || monitor.syncState.lastFetchFailed {
                    Divider().background(Color.white.opacity(0.1))
                    ConnectPanel(monitor: monitor)
                }

                #if PERSONAL_BUILD
                if !minimalist {
                    Divider().background(Color.white.opacity(0.1))
                    PhoneDashboardPanel(monitor: monitor)
                }
                #endif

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

                }

                Divider().background(Color.white.opacity(0.1))
                Button {
                    NSWorkspace.shared.open(URL(string: "https://paradoxica.co.uk")!)
                } label: {
                    ParadoxLockup()
                }
                .buttonStyle(.plain)
                .help("paradoxica.co.uk")
                .markLink()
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
        UpdateWatcher.shared.start()
        #if PERSONAL_BUILD
        // Test switches, Labern's own build only: `Usage --open-manual` / `--open-settings` /
        // `--open-feedback` open that window at launch (for testing resizing); `--cycle-looks`
        // changes look and icon like rapid clicking. None of this is in a published build.
        if CommandLine.arguments.contains("--open-manual") { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { FeedbackManualWindows.shared.openManual() } }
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
        if CommandLine.arguments.contains("--open-feedback") { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { FeedbackManualWindows.shared.openFeedback() } }
        #endif
        sharedMonitor.start()

        // Launch automatically at login, unless Settings › Open at login is off: this used
        // to register again at every launch whatever the switch said.
        if sharedMonitor.settings.launchAtLogin, SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }

        // Its place in the menu bar: next to the system's own icons, where the text has
        // the most room before the notch. Without a saved place, every relaunch queues it
        // behind the other apps' icons, and they take that room. Set once: after a ⌘-drag,
        // macOS keeps the place chosen.
        let place = "NSStatusItem Preferred Position Usage"
        if UserDefaults.standard.object(forKey: place) == nil { UserDefaults.standard.set(0, forKey: place) }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "Usage"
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

        // "5s ago" and "In 10h 50m" are measured against monitor.now, which only moved at
        // a fetch: an open popover showed ages up to a minute old.
        ageTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            if self?.popover.isShown == true { sharedMonitor.now = Date() }
        }
        // The popover sits above every window. A sign-in window, Feedback or the Manual
        // opening underneath it was half covered: the popover gives way. (Settings is
        // placed beside it and keeps it open, as a live preview.)
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, self.popover.isShown, let window = note.object as? NSWindow,
                  let popoverWindow = self.popover.contentViewController?.view.window,
                  window !== popoverWindow, window.title != "Usage Settings", window.isVisible,
                  window.frame.intersects(popoverWindow.frame) else { return }
            self.popover.close()
        }

        // objectWillChange fires before the new value is actually stored, so
        // defer the read by one runloop tick to pick up the settled value.
        // Many changes arrive together (a scan publishes several values): one refresh for the lot.
        changeSubscription = sharedMonitor.objectWillChange.sink { [weak self] _ in
            guard let self, !self.refreshQueued else { return }
            self.refreshQueued = true
            DispatchQueue.main.async { self.refreshQueued = false; self.refresh() }
        }

        // Pulse the menu bar button whenever a new turn is detected.
        turnCountSubscription = sharedMonitor.$turnCount
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pulseMenuBar() }

        registerToggleHotKey()

        // Measure the menu bar again whenever something that moves items changes.
        // The front app, the Space (a full-screen app hides the whole bar), waking and unlocking.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(menuBarMayHaveChanged),
                                                              name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(menuBarMayHaveChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if let window = item.button?.window {
            NotificationCenter.default.addObserver(self, selector: #selector(statusItemMoved),
                                                   name: NSWindow.didMoveNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(statusItemMoved),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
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


    private var refreshQueued = false
    private var ageTimer: Timer?
    /// What the button's title was last set to, so an unchanged title isn't set again.
    private var lastTitleKey = ""

    private func refresh() {
        guard let button = statusItem.button, pulseTimer == nil else { return }   // the pulse refreshes when it ends
        let settings = sharedMonitor.settings
        let percent = sharedMonitor.estimatedPercent
        let separator = menuBarSeparator(settings.separatorStyle)
        var image: NSImage?
        // Everything switched on; if macOS has no room for it all, the parts that fit, in the
        // same order and words ("75% › Resets Tue 11:00"), rather than none of them.
        var titles: [NSAttributedString] = []
        for text in menuBarCandidates(sharedMonitor.menuBarText, separator: separator) {
            if settings.menuBarLook != .classic {
                let content = MenuBarContent.make(look: settings.menuBarLook, settings: settings, percent: percent,
                                                  resetsAt: sharedMonitor.syncState.sessionResetsAt, classicTitle: "",
                                                  menuBarText: text)
                image = content.image(percent: percent)
                titles.append(content.attributedTitle)
            } else {
                image = !settings.showPieIcon ? nil : settings.useRing
                    ? renderRingImage(percent: percent)
                    : renderPieIconImage(percent: percent, trailingGap: 1)
                titles.append(plainTitle(image == nil ? text : separator + text, button))
            }
        }
        let full: NSAttributedString = titles.first ?? plainTitle("", button)
        let nothing = plainTitle(image == nil ? "\(Int(percent.rounded()))%" : "", button)
        measure(button)
        let title: NSAttributedString = titles.first { fits($0, button: button) } ?? nothing

        // Only touch the button when something changed: each set relays out the menu bar.
        let key = "\(settings.menuBarLook.rawValue)|\(title.string)|\(title.size().width)"   // width: the same words may be set smaller
        if key != lastTitleKey {
            lastTitleKey = key
            shownWidth = title.size().width
            shownAt = Date()
            hiddenSince = nil
            edgeSeen = nil
            button.attributedTitle = title
            // Look again once the bar has laid out: there may be room for more, or too little.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.refresh() }
        }
        if button.image !== image { button.image = image }   // icons are cached: same drawing, same object
        reportMenuBar(shown: title, wanted: full, button: button)
    }

    /// For /api/status: what's shown, what was wanted, and the room there is.
    private func reportMenuBar(shown: NSAttributedString, wanted: NSAttributedString, button: NSStatusBarButton) {
        let frame: NSRect = button.window?.frame ?? .zero
        let screen: NSScreen? = button.window?.screen ?? NSScreen.main
        let room: CGFloat = roomForTitle(button) ?? -1
        let notchEnds: CGFloat = notchGap(screen)?.upperBound ?? -1
        var report: [String: Any] = [:]
        report["shown"] = shown.string
        report["shownWidth"] = Int(shown.size().width)
        report["wanted"] = wanted.string
        report["needs"] = Int(wanted.size().width)
        report["room"] = Int(room)
        report["hidden"] = itemHidden(button)
        report["left"] = Int(frame.minX)
        report["right"] = Int(frame.maxX)
        report["notchEnds"] = Int(notchEnds)
        report["leftNeighbours"] = Int(leftNeighbours)
        sharedMonitor.menuBarReport = report
    }

    private func plainTitle(_ text: String, _ button: NSStatusBarButton) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: button.font ?? NSFont.menuBarFont(ofSize: 0)])
    }

    // MARK: Fitting the menu bar
    //
    // macOS hides, without saying so, any item that would run under the notch. So the
    // item starts as the icon, which shows where its right edge sits (items grow leftwards
    // from it), and the space from there to the notch is measured before the text goes in.

    private var shownWidth: CGFloat = 0
    private var shownAt = Date.distantPast
    /// The item's right edge, and its width besides the title, when last seen properly laid out.
    private var rightEdge: CGFloat?
    private var besidesTitle: CGFloat = 40
    /// The narrowest title that got hidden anyway: a front app whose menus run past the
    /// notch, or an item arriving beside this one. Forgotten when the front app or the
    /// screen changes, and when the item's own right edge moves (see `measure`).
    private var tooWide = CGFloat.infinity
    /// The right edge the item settled at once that title had been given up.
    private var tooWideEdge: CGFloat?

    /// The gap the notch leaves in the menu bar, in screen coordinates.
    private func notchGap(_ screen: NSScreen?) -> ClosedRange<CGFloat>? {
        guard let s = screen, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, r.minX > l.maxX
        else { return nil }
        return l.maxX...r.minX
    }

    /// Whether the item can't be seen: ordered out, off the screen, or under the notch.
    private func itemHidden(_ button: NSStatusBarButton) -> Bool {
        guard let window = button.window, window.isVisible, let screen = window.screen ?? NSScreen.main else { return true }
        let frame = window.frame
        if frame.minX < screen.frame.minX || frame.maxX > screen.frame.maxX { return true }
        if let gap = notchGap(screen), frame.minX < gap.upperBound, frame.maxX > gap.lowerBound { return true }
        return false
    }

    /// The widest title there's room for; nil when there's no notch to clear, or nothing measured yet.
    private func roomForTitle(_ button: NSStatusBarButton) -> CGFloat? {
        guard let rightEdge, let gap = notchGap(button.window?.screen ?? NSScreen.main), rightEdge > gap.upperBound
        else { return nil }
        return rightEdge - gap.upperBound - leftNeighbours - besidesTitle - 4
    }

    /// The other apps' items between the notch and this one, when last looked. They take
    /// their width out of the room: growing into them pushes one under the notch and macOS
    /// hides this item for it. Until 2026-12-22 the room was counted as if Usage were the
    /// leftmost item; with MuMaster (36 pt) to its left the full title was tried, hidden and
    /// cut down again every time the front app changed, every few seconds on a busy Mac.
    private var leftNeighbours: CGFloat = 0
    private var leftNeighboursAt = Date.distantPast
    /// What `leftNeighbours` was when `tooWide` was learned.
    private var tooWideLeft: CGFloat = 0

    /// Total width of the status items sitting between `notchEnd` and `frame`, from the
    /// window list (positions only: no permission needed, nothing of their contents).
    private func widthOfItemsToTheLeft(of frame: NSRect, notchEnd: CGFloat) -> CGFloat {
        if Date().timeIntervalSince(leftNeighboursAt) < 1 { return leftNeighbours }
        leftNeighboursAt = Date()
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return leftNeighbours }
        // The window list counts from the top of the first screen; AppKit from its bottom.
        let top = (NSScreen.screens.first?.frame.maxY ?? frame.maxY) - frame.maxY
        var total: CGFloat = 0
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.statusWindow)),
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  bounds.height < 60, abs(bounds.minY - top) < 8,
                  bounds.minX >= notchEnd - 1, bounds.maxX <= frame.minX + 1 else { continue }
            total += bounds.width
        }
        return total
    }

    /// When the item was first seen hidden with the title it has now.
    private var hiddenSince: Date?
    /// A right edge seen once: taken as the item's own only when it is seen again, at rest.
    private var edgeSeen: (edge: CGFloat, at: Date)?

    /// Reads where the item sits, once it has laid out. Run once before each choice of title.
    ///
    /// Until 2026-12-22 one glimpse of the item hidden was remembered as "too wide" until the
    /// front app changed. An item arriving beside Usage for a few seconds (macOS's purple
    /// recording light) cut the title down, and it stayed cut down with the room long since
    /// back: "[Ultra] 26.1%" alone with 120 pt of empty bar beside it. Now a hide is
    /// confirmed a second later (items also slide about for a moment), what is learned is
    /// kept only for the neighbours it was learned among, and it gets one second chance.
    private func measure(_ button: NSStatusBarButton) {
        guard let window = button.window, Date().timeIntervalSince(shownAt) > 0.5, !lastTitleKey.isEmpty
        else { return }   // not laid out yet: what's there can't be trusted
        let lookAgain = { (delay: TimeInterval) in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
        }
        if itemHidden(button) {
            guard let since = hiddenSince else { hiddenSince = Date(); lookAgain(1.0); return }
            guard Date().timeIntervalSince(since) >= 0.9 else { return }
            // A hidden item's frame says nothing about the room: macOS parks it with its
            // left edge just under the notch's end (839…845 here) whatever hid it. So the
            // only thing to learn is that this width did not show. A little under the
            // width itself, so the same words with wider digits ("21.1%" then "25.4%")
            // aren't tried, and hidden, one after another.
            if shownWidth > 0 { tooWide = min(tooWide, shownWidth - 6) }
            tooWideEdge = nil
            return
        }
        hiddenSince = nil
        let edge = window.frame.maxX
        if let known = rightEdge, abs(edge - known) > 2 {
            // On the move: wait until it is seen in the same place twice.
            guard let seen = edgeSeen, abs(seen.edge - edge) <= 2 else {
                edgeSeen = (edge, Date())
                lookAgain(0.5)
                return
            }
            guard Date().timeIntervalSince(seen.at) >= 0.4 else { return }
        }
        edgeSeen = nil
        if let gap = notchGap(window.screen ?? NSScreen.main) {
            leftNeighbours = widthOfItemsToTheLeft(of: window.frame, notchEnd: gap.upperBound)
        }
        if tooWide < .infinity {
            if let learnedAt = tooWideEdge {
                // The neighbours changed since: what didn't fit then may fit now.
                if abs(edge - learnedAt) > 2 || abs(leftNeighbours - tooWideLeft) > 2 {
                    tooWide = .infinity; tooWideEdge = nil; triedWider = false
                    learnedByApp.removeAll()
                }
            } else {
                tooWideEdge = edge
                tooWideLeft = leftNeighbours
                learnedByApp[frontApp] = Learned(tooWide: tooWide, edge: edge, left: leftNeighbours, at: Date())
                tryWiderOnce()
            }
        }
        rightEdge = edge
        besidesTitle = max(0, window.frame.width - shownWidth)
    }

    /// Whether the wider title has had its second chance since the front app, the Space or
    /// the neighbours last changed.
    private var triedWider = false

    /// Some hides pass by themselves: the recording light arriving hid the full title for a
    /// couple of seconds (00:03:44), after which it fitted exactly where it had before. So
    /// what was learned is tried again, once, when the bar has been still for a while. If
    /// it is hidden again (a front app's menus really are in the way) that stands until the
    /// front app, the Space or the neighbours change: two blinks at most, never a loop.
    private func tryWiderOnce() {
        guard !triedWider else { return }
        triedWider = true
        let learned = tooWide, edge = tooWideEdge
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.tooWide == learned, self.tooWideEdge == edge else { return }
            self.tooWide = .infinity
            self.tooWideEdge = nil
            self.learnedByApp[self.frontApp] = nil   // learned again, and kept, if it is hidden again
            self.refresh()
        }
    }

    /// Whether macOS would show the item with this title.
    private func fits(_ title: NSAttributedString, button: NSStatusBarButton) -> Bool {
        guard let window = button.window else { return true }
        let width = title.size().width
        if rightEdge == nil, notchGap(window.screen ?? NSScreen.main) != nil { return false }   // not measured yet
        return width < tooWide && width <= (roomForTitle(button) ?? .infinity)
    }

    /// The item moved or was covered (often by its own resize): look again.
    @objc private func statusItemMoved() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.refresh() }
    }

    /// What was learned with each app in front: its menus are what takes the room.
    private struct Learned { let tooWide: CGFloat, edge: CGFloat, left: CGFloat, at: Date }
    private var learnedByApp: [String: Learned] = [:]
    private var frontApp: String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }

    /// The screen or the front app changed: what didn't fit before may fit now. But not for
    /// an app it was learned with in the last ten minutes: forgetting at every change of
    /// front app meant the full title was tried, hidden and cut down each time that app came
    /// forward again (seen every five seconds on 2026-12-22, 00:45).
    @objc private func menuBarMayHaveChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            if let known = self.learnedByApp[self.frontApp], Date().timeIntervalSince(known.at) < 600 {
                self.tooWide = known.tooWide
                self.tooWideEdge = known.edge
                self.tooWideLeft = known.left
                self.triedWider = true
            } else {
                self.tooWide = .infinity
                self.tooWideEdge = nil
                self.triedWider = false
            }
            self.refresh()
        }
    }

    private func pulseMenuBar() {
        // A spin of the pie as a turn lands: only when the icon is the pie, never with Reduce Motion.
        guard sharedMonitor.settings.menuIcon == .pie,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // One spin at a time. Each new turn used to start the spin again, and nothing else is
        // drawn while it spins: with turns landing faster than a spin lasts (several agents
        // at once) the title never changed and the bar was never measured again.
        guard pulseTimer == nil else { return }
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
            sharedMonitor.now = Date()   // ages as of now, not as of the last fetch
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
        app.mainMenu = editingMenu()
        app.run()
    }

    /// Never on show (a menu bar app has no menus), but ⌘V, ⌘C, ⌘X, ⌘A and ⌘Z only
    /// work in the sign-in windows when the app has an Edit menu that carries them.
    @MainActor
    private static func editingMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(withTitle: "", action: nil, keyEquivalent: "")     // the app's own menu comes first
        let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        item.submenu = edit
        main.addItem(item)
        return main
    }
}

/// Every fetch, one line each, so "it showed 0 while I was burning tokens" can be
/// checked afterwards: when Usage asked, and what claude.ai answered. Figures
/// only (no account details, nothing of what you wrote), on this Mac, 0600,
/// last ~2,000 fetches (about a day and a half at one a minute).
enum FetchLog {
    static let url = stateFileURL.deletingLastPathComponent().appendingPathComponent("fetch-log.jsonl")
    private static var appendsSinceTrim = 0

    static func append(_ fields: [String: Any]) {
        var entry = fields
        entry["at"] = ISO8601DateFormatter().string(from: Date())
        guard JSONSerialization.isValidJSONObject(entry),
              var line = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
        line.append(0x0A)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        handle.seekToEndOfFile(); handle.write(line); try? handle.close()
        appendsSinceTrim += 1
        if appendsSinceTrim >= 200 { appendsSinceTrim = 0; trim() }
    }

    /// The week's figure at each successful fetch still in the log, oldest first.
    static func weeklyReadings() -> [(at: Date, percent: Double)] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let iso = ISO8601DateFormatter()
        var readings: [(at: Date, percent: Double)] = []
        for line in data.split(separator: 0x0A) {
            guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let stamp = entry["at"] as? String, let at = iso.date(from: stamp),
                  let weekly = (entry["weekly"] as? NSNumber)?.doubleValue else { continue }
            readings.append((at: at, percent: weekly))
        }
        return readings
    }

    private static func trim() {
        guard let data = try? Data(contentsOf: url) else { return }
        let lines = data.split(separator: 0x0A)
        guard lines.count > 2000 else { return }
        let kept = Data(lines.suffix(2000).joined(separator: [0x0A])) + [0x0A]
        try? kept.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
