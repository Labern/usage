import XCTest
@testable import UsageCore

final class ElsewhereUsageTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_797_000_000)
    private var resets: Date { t0.addingTimeInterval(4 * 3600) }
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    func testChatUseWithNoLocalTurnsBecomesARow() {
        var u = ElsewhereUsage()
        let oldTurn = at(-8 * 3600)
        u.observe(percent: 6, resetsAt: resets, localTurnAt: oldTurn, now: at(0))
        u.observe(percent: 7, resetsAt: resets, localTurnAt: oldTurn, now: at(60))
        XCTAssertTrue(u.entries.isEmpty)
        u.observe(percent: 7, resetsAt: resets, localTurnAt: oldTurn, now: at(120))
        XCTAssertEqual(u.entries.count, 1)
        XCTAssertEqual(u.entries[0].percent, 1)
        XCTAssertEqual(u.entries[0].lastAt, at(60))
    }

    func testClaudeCodeTurnsAreNotCountedTwice() {
        var u = ElsewhereUsage()
        u.observe(percent: 6, resetsAt: resets, localTurnAt: nil, now: at(0))
        u.observe(percent: 7, resetsAt: resets, localTurnAt: nil, now: at(60))      // ticked first…
        u.observe(percent: 7, resetsAt: resets, localTurnAt: at(62), now: at(65))   // …then the turn was written
        u.observe(percent: 7, resetsAt: resets, localTurnAt: at(62), now: at(400))
        XCTAssertTrue(u.entries.isEmpty)
    }

    func testCloseRisesMergeAndDistantOnesDoNot() {
        var u = ElsewhereUsage()
        var p = 1.0
        for s in [0.0, 60, 120, 2000, 2060] {
            u.observe(percent: p, resetsAt: resets, localTurnAt: nil, now: at(s)); p += 1
        }
        u.observe(percent: p - 1, resetsAt: resets, localTurnAt: nil, now: at(2120))
        XCTAssertEqual(u.entries.map(\.percent), [2, 2])
    }

    func testNewSessionCountsFromZeroAndAResetAloneIsNotUse() {
        var u = ElsewhereUsage()
        u.observe(percent: 40, resetsAt: at(10), localTurnAt: nil, now: at(0))
        u.observe(percent: 0, resetsAt: nil, localTurnAt: nil, now: at(60))
        u.observe(percent: 0, resetsAt: nil, localTurnAt: nil, now: at(120))
        XCTAssertTrue(u.entries.isEmpty)
        u.observe(percent: 2, resetsAt: at(18_000), localTurnAt: nil, now: at(180))
        u.observe(percent: 2, resetsAt: at(18_001), localTurnAt: nil, now: at(240))
        XCTAssertEqual(u.entries.map(\.percent), [2])
    }

    func testSurvivesARelaunch() throws {
        var u = ElsewhereUsage()
        u.observe(percent: 1, resetsAt: resets, localTurnAt: nil, now: at(0))
        u.observe(percent: 2, resetsAt: resets, localTurnAt: nil, now: at(60))
        var back = try JSONDecoder().decode(ElsewhereUsage.self, from: JSONEncoder().encode(u))
        back.observe(percent: 2, resetsAt: resets, localTurnAt: nil, now: at(120))
        XCTAssertEqual(back.entries.map(\.percent), [1])
    }
}
