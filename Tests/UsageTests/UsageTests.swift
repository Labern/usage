import XCTest
@testable import UsageCore

// MARK: - parseTurnUsage

final class ParseTurnUsageTests: XCTestCase {

    func testWellFormedLine_returnsTurnUsage() {
        let line = """
        {"type":"assistant","timestamp":"2026-06-18T10:00:00Z","message":{"id":"msg_abc","model":"claude-sonnet-4-6","usage":{"input_tokens":100,"output_tokens":50,"cache_read_input_tokens":20,"cache_creation_input_tokens":0}}}
        """
        let result = parseTurnUsage(fromLine: line, sessionPath: "/some/path.jsonl")
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.id, "msg_abc")
        XCTAssertEqual(result?.model, "claude-sonnet-4-6")
        XCTAssertEqual(result?.inputTokens, 100)
        XCTAssertEqual(result?.outputTokens, 50)
        XCTAssertEqual(result?.cacheRead, 20)
        XCTAssertEqual(result?.cacheWrite5m, 0)
        XCTAssertEqual(result?.sessionPath, "/some/path.jsonl")
    }

    func testNonAssistantType_returnsNil() {
        let line = """
        {"type":"user","message":{"id":"msg_xyz","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0}}}
        """
        XCTAssertNil(parseTurnUsage(fromLine: line))
    }

    func testMalformedJSON_returnsNil() {
        XCTAssertNil(parseTurnUsage(fromLine: "not json at all"))
        XCTAssertNil(parseTurnUsage(fromLine: ""))
        XCTAssertNil(parseTurnUsage(fromLine: "{"))
    }

    func testMissingUsageBlock_returnsNil() {
        let line = """
        {"type":"assistant","message":{"id":"msg_abc","model":"claude-sonnet-4-6"}}
        """
        XCTAssertNil(parseTurnUsage(fromLine: line))
    }

    func testNestedCacheCreationShape() {
        // Newer API shape: cache_creation is a nested dict
        let line = """
        {"type":"assistant","message":{"id":"msg_new","model":"claude-haiku-4-5","usage":{"input_tokens":200,"output_tokens":80,"cache_read_input_tokens":0,"cache_creation":{"ephemeral_5m_input_tokens":500,"ephemeral_1h_input_tokens":300}}}}
        """
        let result = parseTurnUsage(fromLine: line)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.cacheWrite5m, 500)
        XCTAssertEqual(result?.cacheWrite1h, 300)
    }

    func testLegacyFlatCacheCreationShape() {
        // Older API shape: cache_creation_input_tokens at top level of usage
        let line = """
        {"type":"assistant","message":{"id":"msg_old","model":"claude-opus-4-8","usage":{"input_tokens":300,"output_tokens":120,"cache_read_input_tokens":0,"cache_creation_input_tokens":400}}}
        """
        let result = parseTurnUsage(fromLine: line)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.cacheWrite5m, 400)
        XCTAssertEqual(result?.cacheWrite1h, 0)
    }

    func testFractionalSecondTimestamp_parsedToRealInstant() {
        // Real Claude Code transcripts use millisecond fractional seconds, e.g.
        // "2026-06-18T00:37:42.925Z". A bare ISO8601DateFormatter can't parse
        // these and would silently fall back to Date() (parse time), making turn
        // times read as stale. Assert we recover the real instant instead.
        let line = """
        {"type":"assistant","timestamp":"2026-06-18T00:37:42.925Z","message":{"id":"msg_frac","model":"claude-opus-4-8","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0}}}
        """
        let result = parseTurnUsage(fromLine: line)
        XCTAssertNotNil(result)
        // 2026-06-18T00:37:42.925Z as a reference-date interval.
        let expected = parseUsageDate("2026-06-18T00:37:42.925Z")!
        XCTAssertEqual(result!.timestamp.timeIntervalSinceReferenceDate,
                       expected.timeIntervalSinceReferenceDate, accuracy: 0.01)
        // And it must NOT have fallen back to ~now.
        XCTAssertLessThan(result!.timestamp, Date().addingTimeInterval(-60))
    }

    func testMissingTimestamp_fallsBackWithoutCrash() {
        // No "timestamp" key in the line — should still parse, timestamp ~= now
        let before = Date()
        let line = """
        {"type":"assistant","message":{"id":"msg_no_ts","model":"claude-sonnet-4-6","usage":{"input_tokens":10,"output_tokens":5,"cache_read_input_tokens":0}}}
        """
        let result = parseTurnUsage(fromLine: line)
        let after = Date()
        XCTAssertNotNil(result)
        // Timestamp should be between before and after (i.e., Date() fallback)
        XCTAssertGreaterThanOrEqual(result!.timestamp, before.addingTimeInterval(-1))
        XCTAssertLessThanOrEqual(result!.timestamp, after.addingTimeInterval(1))
    }
}

// MARK: - TurnUsage.weightedCost / freshTokens

final class TurnUsageCostTests: XCTestCase {

    private func makeTurn(model: String, input: Int, output: Int,
                          write5m: Int = 0, write1h: Int = 0, cacheRead: Int = 0) -> TurnUsage {
        TurnUsage(id: "x", sessionPath: "", model: model,
                  inputTokens: input, outputTokens: output,
                  cacheWrite5m: write5m, cacheWrite1h: write1h,
                  cacheRead: cacheRead, timestamp: Date())
    }

    func testWeightedCost_sonnet_knownValues() {
        // sonnet-4-6: $3/M input, $15/M output
        let turn = makeTurn(model: "claude-sonnet-4-6", input: 1_000_000, output: 1_000_000)
        XCTAssertEqual(turn.weightedCost, 18.0, accuracy: 0.001)
    }

    func testWeightedCost_unknownModel_isZero() {
        let turn = makeTurn(model: "claude-unknown-99", input: 1_000_000, output: 1_000_000)
        XCTAssertEqual(turn.weightedCost, 0.0)
    }

    func testWeightedCost_unlistedVersion_fallsBackToFamilyPricing() {
        // "claude-opus-4-5" isn't in pricingTable, but it's clearly an opus —
        // it should price like the opus family ($5/M in, $25/M out), not zero.
        let turn = makeTurn(model: "claude-opus-4-5", input: 1_000_000, output: 1_000_000)
        XCTAssertEqual(turn.weightedCost, 30.0, accuracy: 0.001)
    }

    func testWeightedCost_syntheticModel_staysZero() {
        // "<synthetic>" appears in real transcripts (zero-token system
        // messages); it has no family, so it must keep costing nothing.
        let turn = makeTurn(model: "<synthetic>", input: 1_000_000, output: 1_000_000)
        XCTAssertEqual(turn.weightedCost, 0.0)
    }

    func testWeightedCost_cacheReadIsCharged() {
        // cache read is 10% of input price; $3/M * 0.1 = $0.3/M
        let turn = makeTurn(model: "claude-sonnet-4-6", input: 0, output: 0, cacheRead: 1_000_000)
        XCTAssertEqual(turn.weightedCost, 0.3, accuracy: 0.001)
    }

    func testFreshTokens_includesInputAndBothCacheWrites() {
        let turn = makeTurn(model: "claude-sonnet-4-6", input: 100, output: 50,
                            write5m: 200, write1h: 300, cacheRead: 999)
        // freshTokens = input + cacheWrite5m + cacheWrite1h, NOT cacheRead
        XCTAssertEqual(turn.freshTokens, 600)
    }

    func testFreshTokens_excludesCacheRead() {
        let turn = makeTurn(model: "claude-sonnet-4-6", input: 0, output: 0,
                            write5m: 0, write1h: 0, cacheRead: 1000)
        XCTAssertEqual(turn.freshTokens, 0)
    }
}

// MARK: - turnPercentImpact

final class TurnPercentImpactTests: XCTestCase {

    private let baseDate = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func testSameWindow_percentIncreased_returnsDelta() {
        let previous = baseDate
        let newDate = baseDate.addingTimeInterval(2) // within 120s tolerance
        let result = turnPercentImpact(
            previousPercent: 50.0, previousResetsAt: previous,
            newPercent: 51.5, newResetsAt: newDate
        )
        XCTAssertEqual(try XCTUnwrap(result), 1.5, accuracy: 0.0001)
    }

    func testDifferentWindow_largeJump_returnsNil() {
        let previous = baseDate
        let newDate = baseDate.addingTimeInterval(5 * 3600) // 5h jump = real reset
        let result = turnPercentImpact(
            previousPercent: 80.0, previousResetsAt: previous,
            newPercent: 5.0, newResetsAt: newDate
        )
        XCTAssertNil(result)
    }

    func testPercentDecreased_sameWindow_returnsNil() {
        let previous = baseDate
        let newDate = baseDate.addingTimeInterval(1)
        let result = turnPercentImpact(
            previousPercent: 60.0, previousResetsAt: previous,
            newPercent: 59.0, newResetsAt: newDate
        )
        XCTAssertNil(result)
    }

    func testNoPreviousPercent_returnsNil() {
        let result = turnPercentImpact(
            previousPercent: nil, previousResetsAt: baseDate,
            newPercent: 10.0, newResetsAt: baseDate
        )
        XCTAssertNil(result)
    }

    func testBothResetsNil_returnsNil() {
        // Can't establish sameWindow if either date is nil
        let result = turnPercentImpact(
            previousPercent: 20.0, previousResetsAt: nil,
            newPercent: 21.0, newResetsAt: nil
        )
        XCTAssertNil(result)
    }

    func testExactSamePercent_returnsZero() {
        // >= means exactly equal passes (delta = 0)
        let result = turnPercentImpact(
            previousPercent: 30.0, previousResetsAt: baseDate,
            newPercent: 30.0, newResetsAt: baseDate
        )
        XCTAssertEqual(try XCTUnwrap(result), 0.0, accuracy: 0.0001)
    }
}

// MARK: - parseUsageDate

final class ParseUsageDateTests: XCTestCase {

    func testMicrosecondPrecision_parses() {
        // The format Anthropic actually returns
        let result = parseUsageDate("2026-06-18T03:39:59.404516+00:00")
        XCTAssertNotNil(result)
        // Check it lands in the right ballpark: 2026-06-18
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents(in: TimeZone(identifier: "UTC")!, from: result!)
        XCTAssertEqual(comps.year, 2026)
        XCTAssertEqual(comps.month, 6)
        XCTAssertEqual(comps.day, 18)
    }

    func testStandardISO8601WithFractionalSeconds_parses() {
        let result = parseUsageDate("2026-06-18T12:00:00.000Z")
        XCTAssertNotNil(result)
    }

    func testGarbageString_returnsNil() {
        XCTAssertNil(parseUsageDate("not a date"))
        XCTAssertNil(parseUsageDate(""))
        XCTAssertNil(parseUsageDate("2026-99-99"))
    }
}

// MARK: - sessionRunOutEstimate

final class SessionRunOutEstimateTests: XCTestCase {

    func testNilPercent_returnsNil() {
        XCTAssertNil(sessionRunOutEstimate(percent: nil, resetsAt: Date().addingTimeInterval(3600)))
    }

    func testZeroPercent_returnsNil() {
        XCTAssertNil(sessionRunOutEstimate(percent: 0, resetsAt: Date().addingTimeInterval(3600)))
    }

    func testNilResetsAt_returnsNil() {
        XCTAssertNil(sessionRunOutEstimate(percent: 50, resetsAt: nil))
    }

    func testPaceOutlastsReset_returnsNil() {
        // Session started 4h ago (so 1h remains). Used only 1% over 4h → rate = 0.25%/h.
        // At that rate, 99% remaining → ~396h to run out. Comfortably after the reset → nil.
        let resetsAt = Date().addingTimeInterval(3600) // 1h from now
        let result = sessionRunOutEstimate(percent: 1.0, resetsAt: resetsAt)
        XCTAssertNil(result)
    }

    func testPaceRunsOutBeforeReset_returnsDateBeforeReset() {
        // Session started 4h ago (resetsAt = now + 1h). Used 95% in 4h → rate ~23.75%/h.
        // 5% remaining → ~12.6 minutes. Well before the 1h-away reset.
        let resetsAt = Date().addingTimeInterval(3600)
        let result = sessionRunOutEstimate(percent: 95.0, resetsAt: resetsAt)
        XCTAssertNotNil(result)
        XCTAssertLessThan(result!, resetsAt)
        XCTAssertGreaterThan(result!, Date())
    }
}

// MARK: - generateInsights

final class GenerateInsightsTests: XCTestCase {

    private func makeSession(label: String, turnCount: Int, cost: Double,
                             freshTokens: Int, cacheReadTokens: Int,
                             daysAgo: Double = 0) -> SessionSummary {
        let last = Date().addingTimeInterval(-daysAgo * 86400)
        let first = last.addingTimeInterval(-3600)
        return SessionSummary(
            id: label, label: label, turnCount: turnCount,
            totalWeightedCost: cost, freshTokens: freshTokens,
            cacheReadTokens: cacheReadTokens, firstTimestamp: first, lastTimestamp: last
        )
    }

    func testNothingUnusual_returnsGoodFallback() {
        // Uniform sessions with no rule triggers
        let sessions = (0..<5).map { i in
            makeSession(label: "proj\(i)", turnCount: 5, cost: 0.01,
                        freshTokens: 1000, cacheReadTokens: 3000, daysAgo: Double(i))
        }
        let insights = generateInsights(sessions: sessions, weeklyPercent: nil)
        XCTAssertEqual(insights.count, 1)
        XCTAssertEqual(insights[0].tone, .good)
    }

    func testBusiestConversation_firesWhenOneSessionDominatesTurnCount() {
        let heavy = makeSession(label: "heavy", turnCount: 50, cost: 0.05,
                                freshTokens: 5000, cacheReadTokens: 1000)
        let others = (0..<9).map { i in
            makeSession(label: "light\(i)", turnCount: 5, cost: 0.01,
                        freshTokens: 500, cacheReadTokens: 500, daysAgo: Double(i + 1))
        }
        let insights = generateInsights(sessions: [heavy] + others, weeklyPercent: nil)
        XCTAssert(insights.contains { $0.icon == "💬" }, "Expected busiest-conversation insight")
    }

    func testCostConcentration_firesWhenOneDominatesCost() {
        let expensive = makeSession(label: "expensive", turnCount: 5, cost: 1.0,
                                    freshTokens: 1000, cacheReadTokens: 1000)
        let cheap = makeSession(label: "cheap", turnCount: 5, cost: 0.01,
                                freshTokens: 100, cacheReadTokens: 100, daysAgo: 1)
        let insights = generateInsights(sessions: [expensive, cheap], weeklyPercent: nil)
        XCTAssert(insights.contains { $0.icon == "📊" }, "Expected cost-concentration insight")
    }

    func testLowCacheReuse_firesWhenRatioBelow25Percent() {
        // freshTokens >> cacheReadTokens → very low cache ratio
        let session = makeSession(label: "proj", turnCount: 10, cost: 0.1,
                                  freshTokens: 10000, cacheReadTokens: 100)
        let insights = generateInsights(sessions: [session], weeklyPercent: nil)
        XCTAssert(insights.contains { $0.icon == "♻️" }, "Expected low-cache-reuse insight")
    }

    func testRisingCostPerTurn_firesWhenRecentIsUp30Percent() {
        // 6 sessions: first 3 (recent) have high cost/turn, next 3 (prior) are cheap
        let recent = (0..<3).map { i in
            makeSession(label: "r\(i)", turnCount: 5, cost: 1.0,
                        freshTokens: 1000, cacheReadTokens: 1000, daysAgo: Double(i))
        }
        let prior = (0..<3).map { i in
            makeSession(label: "p\(i)", turnCount: 5, cost: 0.1,
                        freshTokens: 100, cacheReadTokens: 100, daysAgo: Double(i + 3))
        }
        let insights = generateInsights(sessions: recent + prior, weeklyPercent: nil)
        XCTAssert(insights.contains { $0.icon == "⚠️" }, "Expected rising-cost-per-turn insight")
    }

    func testWeeklyPercent_appearsAsInfoInsight() {
        let sessions = [makeSession(label: "proj", turnCount: 5, cost: 0.01,
                                    freshTokens: 1000, cacheReadTokens: 3000)]
        let insights = generateInsights(sessions: sessions, weeklyPercent: 42.0)
        XCTAssert(insights.contains { $0.icon == "📈" }, "Expected weekly-percent insight")
    }

    func testWeeklyPercent_isWarningAbove75() {
        let sessions = [makeSession(label: "proj", turnCount: 5, cost: 0.01,
                                    freshTokens: 1000, cacheReadTokens: 3000)]
        let insights = generateInsights(sessions: sessions, weeklyPercent: 80.0)
        let weekly = insights.first { $0.icon == "📈" }
        XCTAssertEqual(weekly?.tone, .warning)
    }
}

// MARK: - humanizeProjectLabel

final class HumanizeProjectLabelTests: XCTestCase {

    func testHomeDirectory_collapsesToTilde() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // Build the directory-name form: replace "/" with "-" and strip leading "/"
        let dirName = home.replacingOccurrences(of: "/", with: "-")
        let result = humanizeProjectLabel(fromDirectoryName: dirName + "-Desktop-Clean")
        XCTAssert(result.hasPrefix("~/"), "Expected tilde-collapsed path, got: \(result)")
        XCTAssert(result.contains("Desktop/Clean"), "Expected Desktop/Clean in path, got: \(result)")
    }

    func testNonHomePath_expandsToSlash() {
        let result = humanizeProjectLabel(fromDirectoryName: "-tmp-myproject")
        XCTAssertEqual(result, "/tmp/myproject")
    }
}

// MARK: - targetWindowX (window positioning geometry)

final class TargetWindowXTests: XCTestCase {

    private let anchor = NSRect(x: 1200, y: 800, width: 400, height: 600)
    private let screen = NSRect(x: 0, y: 0, width: 1800, height: 1200)

    func testLeftSide_placesWindowToLeftOfAnchor() {
        let x = targetWindowX(windowWidth: 300, anchorFrame: anchor, side: .left, screenVisibleFrame: screen)
        // Expected: anchor.minX - windowWidth - 14 = 1200 - 300 - 14 = 886
        XCTAssertEqual(x, 886, accuracy: 0.5)
    }

    func testRightSide_placesWindowToRightOfAnchor() {
        // Use a wider screen so the 300pt window fits at 1614 without clamping
        let wideScreen = NSRect(x: 0, y: 0, width: 3000, height: 1200)
        let x = targetWindowX(windowWidth: 300, anchorFrame: anchor, side: .right, screenVisibleFrame: wideScreen)
        // Expected: anchor.maxX + 14 = 1600 + 14 = 1614 (fits, no clamp)
        XCTAssertEqual(x, 1614, accuracy: 0.5)
    }

    func testClampsToScreenRight_whenWindowWouldOverflow() {
        // A very wide window on the right would go off-screen
        let x = targetWindowX(windowWidth: 500, anchorFrame: anchor, side: .right, screenVisibleFrame: screen)
        // anchor.maxX + 14 = 1614; window end = 1614 + 500 = 2114 > screen.maxX 1800
        // So clamped: maxX - windowWidth = 1800 - 500 = 1300
        XCTAssertEqual(x, 1300, accuracy: 0.5)
    }

    func testClampsToScreenLeft_whenWindowWouldGoOffLeft() {
        // Anchor very close to left edge, trying to open left
        let leftAnchor = NSRect(x: 50, y: 800, width: 100, height: 200)
        let x = targetWindowX(windowWidth: 300, anchorFrame: leftAnchor, side: .left, screenVisibleFrame: screen)
        // anchor.minX - 300 - 14 = 50 - 314 = -264; clamped to screen.minX = 0
        XCTAssertEqual(x, 0, accuracy: 0.5)
    }
}

// Lines as Claude Code 2.1.334 wrote them when the 5-hour limit was hit (2026-12-02).
final class LimitEventTests: XCTestCase {
    let wrapUp = #"{"type":"user","isMeta":true,"usageLimitNote":"wrap_up","timestamp":"2026-12-02T23:00:39.060Z","message":{"role":"user","content":"[Usage limit reached; …]"}}"#
    let reached = #"{"type":"assistant","timestamp":"2026-12-02T23:03:15.583Z","apiError":"usage_limit_reached","error":"rate_limit","isApiErrorMessage":true,"quotaLimits":{"status":"rejected","resetsAt":1796254200,"rateLimitType":"five_hour","overageStatus":"rejected","upgradePaths":["upgrade_plan","overage"]},"message":{"model":"<synthetic>","role":"assistant"}}"#

    func testWrapUp() {
        let e = parseLimitEvent(fromLine: wrapUp)
        XCTAssertEqual(e?.kind, .wrapUp)
        XCTAssertEqual(e?.timestamp, parseUsageDate("2026-12-02T23:00:39.060Z"))
    }

    func testReached() {
        let e = parseLimitEvent(fromLine: reached)
        XCTAssertEqual(e?.kind, .reached)
        XCTAssertEqual(e?.resetsAt, Date(timeIntervalSince1970: 1796254200))
        XCTAssertEqual(e?.limitType, "five_hour")
        XCTAssertEqual(limitTypeName(e?.limitType), "session")
    }

    func testRelease() {
        let e = parseLimitEvent(fromLine: #"{"type":"user","isMeta":true,"usageLimitNote":"release","timestamp":"2026-12-02T23:03:15.211Z"}"#)
        XCTAssertEqual(e?.kind, .release)
    }

    func testOrdinaryLineIsNotALimit() {
        XCTAssertNil(parseLimitEvent(fromLine: #"{"type":"user","message":{"content":"the usage limit page"}}"#))
    }

    // Ultra, 2026-12-17: Fable spent, week at 73%, and the popover said "Tokens < 0".
    private let now = parseUsageDate("2026-12-17T11:28:00.000Z")!
    private func event(_ type: String?, _ kind: LimitEvent.Kind = .reached) -> LimitEvent {
        LimitEvent(kind: kind, timestamp: now.addingTimeInterval(-4 * 3600),
                   resetsAt: kind == .reached ? now.addingTimeInterval(5 * 86_400) : nil, limitType: type, sessionPath: "")
    }
    private func figures(hasSession: Bool = false, session: Double? = nil, week: Double?, fetched: TimeInterval = -60) -> LimitFigures {
        LimitFigures(fetchedAt: now.addingTimeInterval(fetched), hasSession: hasSession, sessionPercent: session,
                     sessionResetsAt: nil, weeklyPercent: week, weeklyResetsAt: now.addingTimeInterval(5 * 86_400))
    }

    func testTopModelSpent_isNotOutOfUsage() {
        for type in ["seven_day_opus", "seven_day_overage_included"] {
            XCTAssertFalse(limitStillApplies(event(type), figures: figures(week: 73, fetched: -86_400), now: now))
        }
    }

    func testWeekLeft_clearsAnyReportedLimitWithoutASession() {
        for type in ["five_hour", "seven_day", "something_new", nil] {
            XCTAssertFalse(limitStillApplies(event(type), figures: figures(week: 73), now: now))
        }
        XCTAssertFalse(limitStillApplies(event(nil, .wrapUp), figures: figures(week: 73), now: now))
    }

    func testRealLimitsStillShow() {
        XCTAssertTrue(limitStillApplies(event("seven_day"), figures: figures(week: 100), now: now))
        XCTAssertTrue(limitStillApplies(event("five_hour"), figures: figures(hasSession: true, session: 100, week: 40), now: now))
        // Not fetched since the limit was hit: Claude Code's word stands.
        XCTAssertTrue(limitStillApplies(event("seven_day"), figures: figures(week: 73, fetched: -86_400), now: now))
    }

    func testSessionReset_clearsASessionLimit() {
        XCTAssertFalse(limitStillApplies(event("five_hour"), figures: figures(hasSession: true, session: 3, week: 99), now: now))
    }

}

// MARK: - Limit resets and credits (shapes from the live claude.ai response, 2026-12-03)

final class ResetsCreditsTests: XCTestCase {
    private func json(_ s: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any]
    }
    private let now = parseUsageDate("2026-12-03T09:00:00Z")!

    func testThreeResets_oneFullTwoModel() {
        let j = json("""
        {"cedar_ember":{"grants":[
          {"resets_left":1,"paused":false,"ends_at":"2026-12-10T22:00:00+00:00","clears":["five_hour","seven_day"],"gives_back_weekly":false},
          {"resets_left":1,"paused":false,"ends_at":"2027-03-09T07:59:00+00:00","clears":["five_hour","seven_day_overage_included"],"gives_back_weekly":true},
          {"resets_left":1,"paused":false,"ends_at":"2027-03-09T07:59:00+00:00","clears":["five_hour","seven_day_overage_included"],"gives_back_weekly":true}
        ]}}
        """)
        let r = parseLimitResets(j, now: now)!
        XCTAssertEqual(r.total, 3)
        XCTAssertEqual(r.groups.map(\.kind), [.full, .model])
        XCTAssertEqual(r.groups.map(\.count), [1, 2])
        XCTAssertEqual(r.soonestExpiry, parseUsageDate("2026-12-10T22:00:00+00:00"))
    }

    func testUsedExpiredAndPausedResetsDontCount() {
        let j = json("""
        {"cedar_ember":{"grants":[
          {"resets_left":0,"ends_at":"2027-01-01T00:00:00Z","clears":["seven_day"]},
          {"resets_left":1,"ends_at":"2026-12-01T00:00:00Z","clears":["seven_day"]},
          {"resets_left":1,"paused":true,"ends_at":"2027-01-01T00:00:00Z","clears":["seven_day"]}
        ]}}
        """)
        XCTAssertEqual(parseLimitResets(j, now: now)?.total, 0)
    }

    func testNoResetsBlock_isNil() {
        XCTAssertNil(parseLimitResets(json(#"{"five_hour":{}}"#), now: now))
    }

    func testCreditsOff() {
        let c = parseUsageCredits(json("""
        {"spend":{"enabled":false,"balance":null,"used":{"currency":"GBP","amount_minor":0,"exponent":2},
                  "limit":{"currency":"GBP","amount_minor":0,"exponent":2}}}
        """))!
        XCTAssertEqual(c.summary, "Off")
    }

    func testCreditsRemainingOfCap() {
        let c = parseUsageCredits(json("""
        {"spend":{"enabled":true,"used":{"currency":"GBP","amount_minor":3850,"exponent":2},
                  "limit":{"currency":"GBP","amount_minor":5000,"exponent":2}}}
        """))!
        XCTAssertEqual(c.remainingMinor, 1150)
        XCTAssertEqual(c.summary, "£11.50/£50")
    }
}


final class LineScanTests: XCTestCase {
    func testForEachLineLeavesHalfWrittenLine() {
        let data = Data("a\n\nbc\npartial".utf8)
        var lines: [String] = []
        let consumed = JSONL.forEachLine(in: data) { lines.append(String(decoding: $0, as: UTF8.self)) }
        XCTAssertEqual(lines, ["a", "bc"])
        XCTAssertEqual(consumed, 6)                     // "a\n\nbc\n": "partial" waits for its newline
        var rest: [String] = []
        XCTAssertEqual(JSONL.forEachLine(in: data, from: consumed) { rest.append(String(decoding: $0, as: UTF8.self)) }, 0)
        XCTAssertTrue(rest.isEmpty)
    }

    func testBytesAndStringParseTheSame() {
        let line = #"{"type":"assistant","timestamp":"2026-12-03T09:00:00.123Z","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":10,"output_tokens":20,"cache_read_input_tokens":30}}}"#
        let a = parseTurnUsage(fromLine: line)
        let b = JSONL.withBytes(line) { parseTurnUsage(fromBytes: $0) }
        XCTAssertNotNil(a)
        XCTAssertEqual(a?.id, b?.id)
        XCTAssertEqual(a?.cacheRead, 30)
        XCTAssertEqual(a?.timestamp, b?.timestamp)
        XCTAssertNil(parseTurnUsage(fromLine: #"{"type":"user","message":{"content":"usage"}}"#))
    }

    func testContains() {
        JSONL.withBytes("xx\"usage\"yy") { XCTAssertTrue(JSONL.contains($0, Array("\"usage\"".utf8))) }
        JSONL.withBytes("") { XCTAssertFalse(JSONL.contains($0, Array("a".utf8))) }
    }
}


final class FastDateTests: XCTestCase {
    /// The hand-written parser must agree with Foundation's formatters to the microsecond.
    func testMatchesFoundation() {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        for s in ["2026-06-18T00:37:42.925Z", "2024-02-29T23:59:59.001Z", "1999-12-31T00:00:00.5Z"] {
            XCTAssertEqual(parseUsageDate(s)!.timeIntervalSince1970, iso.date(from: s)!.timeIntervalSince1970, accuracy: 1e-6, s)
        }
        for s in ["2026-12-10T22:00:00+00:00", "2026-12-03T09:00:00Z", "2026-03-29T01:30:00+05:30", "2026-01-01T00:00:00-08:00"] {
            XCTAssertEqual(parseUsageDate(s)!.timeIntervalSince1970, plain.date(from: s)!.timeIntervalSince1970, accuracy: 1e-6, s)
        }
        let micro = parseUsageDate("2026-06-18T03:39:59.404516+00:00")!
        XCTAssertEqual(micro.timeIntervalSince1970, plain.date(from: "2026-06-18T03:39:59+00:00")!.timeIntervalSince1970 + 0.404516, accuracy: 1e-6)
        XCTAssertNil(parseUsageDate("not a date"))
        XCTAssertNil(parseUsageDate("2026-13-01T00:00:00Z"))
    }
}


final class RecentBurnTests: XCTestCase {
    func testPaceOfLastHalfHour() {
        let now = Date()
        // 6% used in the last 30 min (0.2% per minute), 40% used: 60% left -> 300 min.
        let impacts = [(now.addingTimeInterval(-60), 3.0), (now.addingTimeInterval(-1200), 3.0),
                       (now.addingTimeInterval(-7200), 50.0)]          // outside the window: ignored
        let t = recentBurnEstimate(percent: 40, impacts: impacts, complete: true, now: now)!
        XCTAssertEqual(t.timeIntervalSince(now), 300 * 60, accuracy: 1)
    }
    func testIdleIsNil() {
        let now = Date()
        XCTAssertNil(recentBurnEstimate(percent: 10, impacts: [(now.addingTimeInterval(-4000), 2)], complete: true, now: now))
    }
    func testFullListUsesOldestTurn() {
        let now = Date()
        // List full: 10 turns of 1% over the last 10 minutes -> 1% per minute, 50% left -> 50 min.
        let impacts = (0..<10).map { (now.addingTimeInterval(-Double($0) * 60 - 60), 1.0) }
        let t = recentBurnEstimate(percent: 50, impacts: impacts, complete: false, now: now)!
        XCTAssertEqual(t.timeIntervalSince(now), 50 * 60, accuracy: 1)
    }
}

// MARK: - Plans

final class PlanTests: XCTestCase {

    func testUltra_fromOrganizationRecord() {
        let org: [String: Any] = ["rate_limit_tier": "default_claude_max_20x",
                                  "analytics_subscription_plan": "claude_max 20x",
                                  "capabilities": ["chat", "claude_max"]]
        let plan = parsePlan(organization: org)
        XCTAssertEqual(plan?.name, "Ultra")   // Claude's own app calls max_20x Ultra
        XCTAssertEqual(plan?.hasSessionLimit, true)
    }

    func testPlanName_neverDecidesSessions() {
        // Ultra has a five-hour session; only the usage response can say a plan has none.
        let plan = parsePlan(organization: ["rate_limit_tier": "default_claude_ultra", "capabilities": ["chat"]])
        XCTAssertEqual(plan?.name, "Ultra")
        XCTAssertEqual(plan?.hasSessionLimit, true)
    }

    func testOtherPlans() {
        XCTAssertEqual(planName(from: "default_claude_max_5x"), "Max")
        XCTAssertEqual(planName(from: "default_claude_pro"), "Pro")
        XCTAssertEqual(planName(from: "chat claude_pro"), "Pro")
        XCTAssertEqual(planName(from: "claude_team"), "Team")
        XCTAssertNil(planName(from: "chat"))
    }

    func testUnknownRecord_returnsNil() {
        XCTAssertNil(parsePlan(organization: ["capabilities": ["chat"]]))
    }

    func testPlanFromUsageTierStamp() {
        let json: [String: Any] = ["cedar_ember": ["event_props": ["tier": "claude_max_20x"]]]
        XCTAssertEqual(parsePlan(usage: json)?.name, "Ultra")
    }

    func testUsageHasSession() {
        XCTAssertTrue(usageHasSession(["five_hour": ["utilization": 0]]))
        XCTAssertTrue(usageHasSession(["five_hour": NSNull(), "limits": [["kind": "session"]]]))
        XCTAssertFalse(usageHasSession(["five_hour": NSNull(), "limits": [["kind": "weekly_all"]]]))
        XCTAssertFalse(usageHasSession([:]))
    }

    func testResetMoment_todayIsTimeOnly_laterHasDay() {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let later = now.addingTimeInterval(3 * 86_400)
        XCTAssertFalse(resetMomentText(now.addingTimeInterval(60), now: now).isEmpty)
        let weekday = later.formatted(.dateTime.weekday(.abbreviated))
        XCTAssertTrue(resetMomentText(later, now: now).contains(weekday))
    }
}

// MARK: - Work done outside this Mac's transcripts (shapes from the live response, 2026-12-17)

final class ElsewhereUseTests: XCTestCase {
    private let now = parseUsageDate("2026-12-17T13:00:00.000Z")!
    private func shares(_ code: Double, _ chat: Double, _ cowork: Double) -> [WeekShare] {
        [WeekShare(key: "claude_code", name: "Claude Code", percent: code), WeekShare(key: "chat", name: "Chats", percent: chat),
         WeekShare(key: "cowork", name: "Cowork", percent: cowork)]
    }

    func testParsesTheLiveShape() throws {
        let text = #"{"seven_day":{"utilization":74,"utilization_precise":73.4},"seven_day_breakdown":{"rows":[{"key":"claude_code","display_name":"Claude Code","percent_of_limit":40,"percent":54},{"key":"chat","display_name":"Chats","percent_of_limit":10,"percent":14},{"key":"cowork","display_name":"Cowork","percent_of_limit":24,"percent":32}]}}"#
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(preciseWeeklyPercent(json)), 73.4, accuracy: 0.001)
        XCTAssertEqual(parseWeekShares(json), shares(40, 10, 24))
    }

    func testARiseWithNoLocalTurns_isAllElsewhere() throws {
        XCTAssertEqual(try XCTUnwrap(elsewherePercent(rise: 0.3, localCost: 0, factor: nil)), 0.3, accuracy: 0.001)
    }

    func testLocalTurnsAreTakenOff() throws {
        XCTAssertNil(elsewherePercent(rise: 0.2, localCost: 2, factor: 0.1))
        XCTAssertEqual(try XCTUnwrap(elsewherePercent(rise: 0.5, localCost: 2, factor: 0.1)), 0.3, accuracy: 0.001)
        XCTAssertNil(elsewherePercent(rise: 0.5, localCost: 2, factor: nil))
    }

    func testNamedAfterTheRowThatMoved() {
        XCTAssertEqual(elsewhereName(previous: shares(40, 10, 24), current: shares(40, 10, 25), hadLocalTurns: false), "Cowork")
        XCTAssertNil(elsewhereName(previous: shares(40, 10, 24), current: shares(41, 10, 24), hadLocalTurns: true))
        XCTAssertNil(elsewhereName(previous: shares(40, 10, 24), current: shares(40, 10, 24), hadLocalTurns: false))
    }

    func testOneStretchIsOneRow() {
        var list = addingElsewhere(0.1, name: nil, at: now, to: [])
        list = addingElsewhere(0.2, name: "Cowork", at: now.addingTimeInterval(60), to: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].name, "Cowork")
        XCTAssertEqual(list[0].percent, 0.3, accuracy: 0.001)
        list = addingElsewhere(0.1, name: "Chats", at: now.addingTimeInterval(120), to: list)
        list = addingElsewhere(0.1, name: "Chats", at: now.addingTimeInterval(3600), to: list)
        XCTAssertEqual(list.map(\.name), ["Chats", "Chats", "Cowork"])
    }

    func testFactorLeansTowardsTheLowerReadings() throws {
        XCTAssertEqual(learnedWeeklyFactor(previous: nil, rise: 0.2, localCost: 2), 0.1)
        XCTAssertEqual(try XCTUnwrap(learnedWeeklyFactor(previous: 0.1, rise: 1, localCost: 2)), 0.12, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(learnedWeeklyFactor(previous: 0.1, rise: 0.1, localCost: 2)), 0.085, accuracy: 0.001)
    }
}

final class MenuBarTextTests: XCTestCase {
    func testPartsComeOffTheEnd() {
        XCTAssertEqual(menuBarCandidates("75%  ›  Resets Tue 11:00  ›  Fable out", separator: "  ›  "),
                       ["75%  ›  Resets Tue 11:00  ›  Fable out", "75%  ›  Resets Tue 11:00", "75%"])
        XCTAssertEqual(menuBarCandidates("", separator: "  ›  "), [""])
    }

    func testDecimalsOnlyWhenAskedFor() {
        XCTAssertEqual(percentText(79, decimals: false), "79%")
        XCTAssertEqual(percentText(78.1, decimals: true), "78.1%")
    }

    func testUltraGoesBeforeAnyContent() {
        XCTAssertEqual(menuBarCandidates("[Ultra] 75%  ›  Resets Tue 11:00", separator: "  ›  "),
                       ["[Ultra] 75%  ›  Resets Tue 11:00", "75%  ›  Resets Tue 11:00", "[Ultra] 75%", "75%"])
    }
}

final class LastPercentTests: XCTestCase {
    func testReads99UntilReallySpent() {
        XCTAssertEqual(usedPercent(["utilization": 100, "utilization_precise": 99.1]), 99)
        XCTAssertEqual(usedPercent(["utilization": 100, "utilization_precise": 100]), 100)
        XCTAssertEqual(usedPercent(["utilization": 79, "utilization_precise": 78.1]), 79)
        XCTAssertEqual(usedPercent(["utilization": 100, "utilization_precise": NSNull()]), 100)
        XCTAssertEqual(usedPercent(["utilization": 100, "utilization_precise": 99.6, "locked_reason": "limit"]), 100)
        XCTAssertEqual(usedPercent(["percent": 100, "percent_precise": 99.5], whole: "percent", precise: "percent_precise"), 99)
        XCTAssertNil(usedPercent([:]))
    }

    func testAnOldWrapUpDoesNotMean99IsOut() {
        let now = parseUsageDate("2026-12-21T12:00:00.000Z")!
        func applies(_ week: Double, hoursAgo: Double) -> Bool {
            let event = LimitEvent(kind: .wrapUp, timestamp: now.addingTimeInterval(-hoursAgo * 3600), resetsAt: nil, limitType: nil, sessionPath: "")
            let figures = LimitFigures(fetchedAt: now, hasSession: false, sessionPercent: nil, sessionResetsAt: nil,
                                       weeklyPercent: week, weeklyResetsAt: now.addingTimeInterval(86_400))
            return limitStillApplies(event, figures: figures, now: now)
        }
        XCTAssertFalse(applies(99, hoursAgo: 48))
        XCTAssertTrue(applies(99, hoursAgo: 0.1))
        XCTAssertTrue(applies(100, hoursAgo: 48))
    }
}

// MARK: - API credits (the Console's shape, 2026-12-18; made-up amounts)

final class APICreditsTests: XCTestCase {
    private func json(_ s: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(s.utf8)) as! [String: Any]
    }

    func testLeftOfGranted_sameFormAsCredits() {
        // The total is a cent above the grants' sum: each is rounded on its own.
        let c = parseAPICredits(json("""
        {"amount":4250,"currency":"USD","tranches":[],"promo_tranches":[
          {"remaining_amount_minor_units":1250,"granted_amount_minor_units":2000},
          {"remaining_amount_minor_units":2999,"granted_amount_minor_units":3000}]}
        """))!
        XCTAssertEqual(c.summary, "$42.50/$50")
    }

    func testOnlyTheBalanceWhenGrantsDontAddUp() {
        let c = parseAPICredits(json("""
        {"amount":9000,"currency":"USD","tranches":[],"promo_tranches":[
          {"remaining_amount_minor_units":1000,"granted_amount_minor_units":10000}]}
        """))!
        XCTAssertEqual(c.summary, "$90")
        XCTAssertEqual(parseAPICredits(json(#"{"amount":0,"currency":"USD"}"#))?.summary, "$0")
        XCTAssertNil(parseAPICredits(json(#"{"error":{}}"#)))
    }

    func testPicksTheAPIOrganisation() {
        let orgs: [[String: Any]] = [["uuid": "plan", "capabilities": ["chat", "claude_max"]],
                                     ["uuid": "console", "capabilities": ["api", "api_individual"]]]
        XCTAssertEqual(apiOrganizationID(orgs), "console")
        XCTAssertEqual(apiOrganizationID(orgs, preferred: "plan"), "console")
        XCTAssertNil(apiOrganizationID([orgs[0]]))
    }
}
