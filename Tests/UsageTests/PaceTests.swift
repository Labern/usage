import XCTest
@testable import UsageCore

/// The burn prediction's pace, and how its time is said (Pace.swift).
final class PaceTests: XCTestCase {
    private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    // MARK: The week of 2026-12-21, as the fetch log recorded it

    private var weekEnds: Date { utc("2026-12-22T11:00:00Z") }

    func testBurnAfterAResetTokenPacesFromTheReset() {
        // Reset at 21:22; 26% by 23:43. At that pace: out at about 06:24, before the 11:00 reset.
        let baseline = PaceBaseline(at: utc("2026-12-21T21:22:01Z"), percent: 0, windowEndsAt: weekEnds)
        let now = utc("2026-12-21T23:43:00Z")
        let burn = burnEstimate(percent: 26, resetsAt: weekEnds, windowLength: 7 * 86_400, baseline: baseline, now: now)!
        XCTAssertEqual(burn.timeIntervalSince(utc("2026-12-22T06:24:00Z")), 0, accuracy: 120)
        XCTAssertLessThan(burn, weekEnds)
    }

    func testTheSameWeekWithoutABaselineLandedInJanuary() {
        // What was shown: the pace spread over the whole week since the 15th.
        let now = utc("2026-12-21T23:43:00Z")
        let burn = burnEstimate(percent: 26, resetsAt: weekEnds, windowLength: 7 * 86_400, baseline: nil, now: now)!
        XCTAssertGreaterThan(burn, utc("2027-01-05T00:00:00Z"))
    }

    func testABaselineFromAnotherWindowIsIgnored() {
        let stale = PaceBaseline(at: utc("2026-12-14T21:00:00Z"), percent: 0, windowEndsAt: utc("2026-12-15T11:00:00Z"))
        let now = utc("2026-12-21T23:43:00Z")
        XCTAssertEqual(burnEstimate(percent: 26, resetsAt: weekEnds, windowLength: 7 * 86_400, baseline: stale, now: now),
                       burnEstimate(percent: 26, resetsAt: weekEnds, windowLength: 7 * 86_400, baseline: nil, now: now))
    }

    func testWithoutABaselineItIsTheOriginalEstimate() {
        // A five-hour session, 40% used two hours in: 3 more hours at that pace.
        let now = utc("2026-12-21T12:00:00Z")
        let resets = now.addingTimeInterval(3 * 3600)
        let burn = burnEstimate(percent: 40, resetsAt: resets, windowLength: 5 * 3600, now: now)!
        XCTAssertEqual(burn.timeIntervalSince(now), 3 * 3600, accuracy: 1)
    }

    func testNoBurnWithoutUseOrAReset() {
        let now = utc("2026-12-21T12:00:00Z")
        XCTAssertNil(burnEstimate(percent: nil, resetsAt: weekEnds, windowLength: 7 * 86_400, now: now))
        XCTAssertNil(burnEstimate(percent: 0, resetsAt: weekEnds, windowLength: 7 * 86_400, now: now))
        XCTAssertNil(burnEstimate(percent: 30, resetsAt: nil, windowLength: 7 * 86_400, now: now))
    }

    func testNothingUsedSinceTheResetIsNoPace() {
        let baseline = PaceBaseline(at: utc("2026-12-21T21:22:00Z"), percent: 3, windowEndsAt: weekEnds)
        let now = utc("2026-12-21T22:00:00Z")
        XCTAssertNil(burnEstimate(percent: 3, resetsAt: weekEnds, windowLength: 7 * 86_400, baseline: baseline, now: now))
        // Seconds after the reset is not yet a pace either.
        XCTAssertNil(runOutEstimate(percent: 1, since: now.addingTimeInterval(-20), now: now))
    }

    func testUsedUpIsNow() {
        let now = utc("2026-12-21T12:00:00Z")
        XCTAssertEqual(runOutEstimate(percent: 100, since: now.addingTimeInterval(-3600), now: now), now)
    }

    // MARK: Keeping the baseline

    func testAFallWithinTheWindowStartsANewBaseline() {
        let now = utc("2026-12-21T21:22:00Z")
        let b = paceBaseline(nil, previousPercent: 99.6, previousWindowEndsAt: weekEnds,
                             percent: 0, windowEndsAt: weekEnds, now: now)
        XCTAssertEqual(b, PaceBaseline(at: now, percent: 0, windowEndsAt: weekEnds))
    }

    func testARiseKeepsTheBaseline() {
        let known = PaceBaseline(at: utc("2026-12-21T21:22:00Z"), percent: 0, windowEndsAt: weekEnds)
        let b = paceBaseline(known, previousPercent: 12, previousWindowEndsAt: weekEnds,
                             percent: 12.4, windowEndsAt: weekEnds, now: utc("2026-12-21T22:00:00Z"))
        XCTAssertEqual(b, known)
    }

    func testANewWindowDropsTheBaseline() {
        let known = PaceBaseline(at: utc("2026-12-21T21:22:00Z"), percent: 0, windowEndsAt: weekEnds)
        let next = utc("2026-12-29T11:00:00Z")
        // The figure falls to zero as the week rolls over: that is the window's own start, not a reset within it.
        XCTAssertNil(paceBaseline(known, previousPercent: 80, previousWindowEndsAt: weekEnds,
                                  percent: 0, windowEndsAt: next, now: utc("2026-12-22T11:01:00Z")))
    }

    func testARoundingDipIsNotAReset() {
        // The whole-number reading (18) followed by the precise one (17.3) of the same figure.
        XCTAssertNil(paceBaseline(nil, previousPercent: 18, previousWindowEndsAt: weekEnds,
                                  percent: 17.3, windowEndsAt: weekEnds, now: utc("2026-12-21T22:00:00Z")))
    }

    func testNoWindowNoBaseline() {
        let known = PaceBaseline(at: utc("2026-12-21T21:22:00Z"), percent: 0, windowEndsAt: weekEnds)
        XCTAssertNil(paceBaseline(known, previousPercent: 50, previousWindowEndsAt: weekEnds,
                                  percent: 10, windowEndsAt: nil, now: utc("2026-12-21T22:00:00Z")))
    }

    // MARK: Finding a reset in the fetch log

    func testTheLastFallInTheLogIsFound() {
        let since = utc("2026-12-15T11:00:00Z")
        let log: [(at: Date, percent: Double)] = [
            (utc("2026-12-14T10:00:00Z"), 60), (utc("2026-12-15T11:05:00Z"), 0),      // the week rolling over
            (utc("2026-12-21T21:21:01Z"), 100), (utc("2026-12-21T21:22:01Z"), 0),     // the Reset Token
            (utc("2026-12-21T21:40:00Z"), 4), (utc("2026-12-21T23:40:00Z"), 26),
        ]
        let drop = lastDrop(in: log, since: since)
        XCTAssertEqual(drop?.at, utc("2026-12-21T21:22:01Z"))
        XCTAssertEqual(drop?.percent, 0)
    }

    func testTheWeekRollingOverIsNotAFall() {
        let since = utc("2026-12-15T11:00:00Z")
        let log: [(at: Date, percent: Double)] = [
            (utc("2026-12-15T10:59:00Z"), 60), (utc("2026-12-15T11:05:00Z"), 0), (utc("2026-12-16T11:05:00Z"), 9),
        ]
        XCTAssertNil(lastDrop(in: log, since: since))
    }

    // MARK: Saying the time

    func testAClockTimeKeepsItsLeadingZero() {
        let gmt = TimeZone(identifier: "GMT")!
        XCTAssertEqual(clockText(utc("2027-01-14T02:18:00Z"), locale: Locale(identifier: "en_GB"), timeZone: gmt), "02:18")
        XCTAssertEqual(clockText(utc("2027-01-14T11:00:00Z"), locale: Locale(identifier: "en_GB"), timeZone: gmt), "11:00")
    }

    func testAMomentTodayIsItsTimeAlone() {
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let later = noon.addingTimeInterval(3 * 3600)
        XCTAssertEqual(burnMomentText(later, now: noon), clockText(later))
    }

    func testAMomentThisWeekNamesItsDay() {
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let later = noon.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(burnMomentText(later, now: noon),
                       later.formatted(.dateTime.weekday(.abbreviated)) + " " + clockText(later))
    }

    func testAMomentWeeksAwayGivesItsDate() {
        // "Fri 15:26" for a Friday in three and a half weeks read as this Friday.
        let calendar = Calendar.current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let later = noon.addingTimeInterval(24 * 86_400)
        let text = burnMomentText(later, now: noon)
        XCTAssertEqual(text, later.formatted(.dateTime.day().month(.abbreviated)) + " " + clockText(later))
        XCTAssertFalse(text.hasPrefix(later.formatted(.dateTime.weekday(.abbreviated))))
        // Exactly a week away is the same weekday as today: the date, not the day.
        let week = noon.addingTimeInterval(7 * 86_400)
        XCTAssertEqual(burnMomentText(week, now: noon),
                       week.formatted(.dateTime.day().month(.abbreviated)) + " " + clockText(week))
    }
}

/// The week's percent per unit of local cost (ElsewhereUse.swift).
final class WeeklyFactorTests: XCTestCase {
    func testOneReadingCannotSwampTheFactor() throws {
        // 3% of the week while this Mac did almost nothing: a cloud session's work.
        // Unbounded, the reading is 3000 and a twentieth of it made the factor 150.
        let learned = try XCTUnwrap(learnedWeeklyFactor(previous: 0.5, rise: 3, localCost: 0.001))
        XCTAssertEqual(learned, 0.5 + (5 - 0.5) * 0.05, accuracy: 0.0001)
    }

    func testAnOrdinaryHigherReadingCountsInFull() throws {
        XCTAssertEqual(try XCTUnwrap(learnedWeeklyFactor(previous: 0.1, rise: 1, localCost: 2)), 0.12, accuracy: 0.001)
    }
}
