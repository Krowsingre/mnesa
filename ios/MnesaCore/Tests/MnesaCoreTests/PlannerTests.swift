import XCTest
@testable import MnesaCore

final class PlannerTests: XCTestCase {
    let planner = SchedulePlanner()

    func testNewEndlessRemindersUseTheCheapestMethod() throws {
        for (count, unit, slots) in [(1, .minutes, 1), (7, .minutes, 1), (5, .minutes, 1), (50, .minutes, 1), (30, .minutes, 1),
                                     (3, .hours, 1), (1, .days, 1), (1, .weeks, 1), (10, .days, 1),
                                     (10, .seconds, 6), (30, .seconds, 2), (5, .seconds, 12)] as [(Int, TimeUnit, Int)] {
            guard case .ready(let plan) = planner.plan(try reminder(count, unit), now: nine, slotsUsedByOthers: 0) else {
                XCTFail("\(count) \(unit)"); continue
            }
            XCTAssertEqual(plan.coverage, .endless)
            XCTAssertEqual(plan.requests.count, slots, "\(count) \(unit)")
        }
    }

    func testLargePatternsAreNeverChosen() throws {
        XCTAssertEqual(SchedulePlanner.patternCost(seconds: 420), 1440)
        XCTAssertNil(SchedulePlanner.patternCost(seconds: 3000 * 7))
        // Resumed with 3 of 7 minutes left: only a fresh interval can stay endless.
        let r = try reminder(7, .minutes).paused(now: at(4)).resumed(now: at(10))
        guard case .needsChoice(let choice) = planner.plan(r, now: at(10), slotsUsedByOthers: 0) else { return XCTFail() }
        XCTAssertEqual(choice.restart?.coverage, .endless)
        XCTAssertEqual(choice.restart?.reminder.nextDue, at(17))
        XCTAssertEqual(choice.limited?.requests.first?.trigger, .once(at(13)))
        XCTAssertEqual(choice.limited?.requests.count, 48)
    }

    func testSecondsThatCannotRepeatOfferNoRestart() throws {
        guard case .needsChoice(let choice) = planner.plan(try reminder(7, .seconds), now: nine, slotsUsedByOthers: 0) else { return XCTFail() }
        XCTAssertNil(choice.restart)
        XCTAssertNotNil(choice.limited)
    }

    func testFiniteReminders() throws {
        let r = try reminder(15, .minutes, for: Span(8, .hours))
        guard case .ready(let plan) = planner.plan(r, now: nine, slotsUsedByOthers: 28) else { return XCTFail() }
        XCTAssertEqual(plan.coverage, .complete)
        XCTAssertEqual(plan.requests.count, 32)
        guard case .needsChoice(let choice) = planner.plan(r, now: nine, slotsUsedByOthers: 29) else { return XCTFail() }
        XCTAssertNil(choice.restart)
        XCTAssertEqual(choice.limited?.coverage, .limited(through: at(15 * 19)))
        guard case .needsChoice(let none) = planner.plan(r, now: nine, slotsUsedByOthers: 60) else { return XCTFail() }
        XCTAssertNil(none.limited)
    }

    /// Every plan must fire exactly when the reminder says, whatever its phase.
    func testPlannedDatesMatchTheReminder() async throws {
        for (count, unit) in [(5, .seconds), (10, .seconds), (7, .minutes), (15, .minutes), (20, .minutes), (1, .hours), (8, .hours), (1, .days), (1, .weeks)] as [(Int, TimeUnit)] {
            for remaining in [nil, 1, 299, 86_399] as [Int?] {
                let clock = TestClock(), phone = FakeNotifications(clock)
                clock.now = nine.addingTimeInterval(0.7)
                var r = try draft(count, unit).reminder(editing: nil, now: clock.now)
                if let remaining, remaining < r.intervalSeconds { r.nextDue = clock.now.wholeSecond.addingTimeInterval(Double(remaining)) }
                guard case .ready(let plan) = planner.plan(r, now: clock.now, slotsUsedByOthers: 0) else { continue }
                for request in plan.requests { try await phone.add(request) }
                let end = clock.now.addingTimeInterval(Double(r.intervalSeconds) * 30)
                let fired = await phone.firings(through: end)
                XCTAssertEqual(fired, r.occurrences(after: clock.now, limit: 40).filter { $0 <= end }, "\(count) \(unit) \(remaining ?? 0)")
            }
        }
    }
}
