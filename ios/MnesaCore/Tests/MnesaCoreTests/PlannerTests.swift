import XCTest
@testable import MnesaCore

final class PlannerTests: XCTestCase {
    let planner = SchedulePlanner()

    func testNewEndlessRemindersUseTheCheapestMethod() throws {
        for (count, unit, slots) in [(1, .minutes, 1), (7, .minutes, 1), (5, .minutes, 1), (50, .minutes, 1), (30, .minutes, 1),
                                     (3, .hours, 1), (1, .days, 1), (1, .weeks, 1), (10, .days, 1)] as [(Int, TimeUnit, Int)] {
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
        XCTAssertEqual(choice.limited?.requests.count, 32)
    }

    func testRemindersWithAnEnd() throws {
        // Ends exactly by itself.
        guard case .ready(let short) = planner.plan(try reminder(1, .hours, for: Span(36, .hours)), now: nine, slotsUsedByOthers: 0) else { return XCTFail() }
        XCTAssertEqual(short.coverage, .complete)
        XCTAssertEqual(short.requests.count, 1)
        // Everything the audit found blocked, and the longest that fits.
        for (minutes, hours, count) in [(7, 4, 34), (7, 7, 60), (15, 6, 24), (15, 12, 4), (30, 24, 2), (45, 36, 32), (60, 63, 1), (10, 36, 6), (1, 36, 1), (60, 24 * 60, 9), (90, 24 * 7, 16)] {
            guard case .ready(let plan) = planner.plan(try reminder(minutes, .minutes, for: Span(hours, .hours)), now: nine, slotsUsedByOthers: 0) else { XCTFail("\(minutes)"); continue }
            XCTAssertEqual(plan.coverage, .complete)
            XCTAssertEqual(plan.requests.count, count)
        }
        // Too long to set at once: never extended or shortened without asking.
        for (count, unit) in [(50, .minutes), (7, .minutes), (11, .minutes)] as [(Int, TimeUnit)] {
            guard case .needsChoice(let choice) = planner.plan(try reminder(count, unit, for: Span(72, .hours)), now: nine, slotsUsedByOthers: 0) else { XCTFail(); continue }
            XCTAssertNil(choice.restart)
            XCTAssertEqual(choice.limited?.coverage, .limited(through: at(Double(32 * count))))
        }
        guard case .needsChoice(let none) = planner.plan(try reminder(7, .minutes, for: Span(2, .days)), now: nine, slotsUsedByOthers: 63) else { return XCTFail() }
        XCTAssertNil(none.limited)
    }

    func testUnusualIntervalsWithoutAnEndTakeOneRequest() throws {
        for minutes in [1, 7, 45, 75, 90, 105, 150] {
            guard case .ready(let plan) = planner.plan(try reminder(minutes, .minutes), now: nine, slotsUsedByOthers: 62) else { XCTFail("\(minutes)"); continue }
            XCTAssertEqual(plan.requests.map(\.trigger).count, 1)
            XCTAssertEqual(plan.coverage, .endless)
        }
    }

    func testQuietHoursWithoutAnEnd() throws {
        for (minutes, slots) in [(30, 32), (60, 16), (120, 8), (180, 5), (240, 4), (360, 3), (480, 2), (720, 2), (1440, 1), (10080, 1)] {
            var d = draft(minutes, .minutes)
            d.hasQuiet = true
            guard case .ready(let plan) = planner.plan(try d.reminder(editing: nil, now: nine), now: nine, slotsUsedByOthers: 0) else { XCTFail("\(minutes)"); continue }
            XCTAssertEqual(plan.coverage, .endless)
            XCTAssertEqual(plan.requests.count, slots, "\(minutes)")
        }
        for minutes in [7, 10, 300] {
            var d = draft(minutes, .minutes)
            d.hasQuiet = true
            guard case .needsChoice(let choice) = planner.plan(try d.reminder(editing: nil, now: nine), now: nine, slotsUsedByOthers: 0) else { XCTFail("\(minutes)"); continue }
            XCTAssertNil(choice.restart)
            XCTAssertEqual(choice.limited?.requests.count, 32)
        }
    }

    /// Every plan must fire exactly when the reminder says, whatever its phase.
    func testPlannedDatesMatchTheReminder() async throws {
        for (count, unit) in [(1, .minutes), (7, .minutes), (15, .minutes), (20, .minutes), (1, .hours), (8, .hours), (1, .days), (1, .weeks)] as [(Int, TimeUnit)] {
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

    /// The same for schedules with an end, skipped hours or both, including coverage that stops early.
    func testPackedSchedulesFireExactlyAsPromised() async throws {
        let lengths: [Span?] = [Span(5, .hours), Span(36, .hours), Span(9, .days), Span(40, .days), nil]
        let hours: [QuietHours?] = [nil, QuietHours(start: 1380, end: 420), QuietHours(start: 725, end: 790)]
        for (count, unit) in [(1, .minutes), (7, .minutes), (15, .minutes), (45, .minutes), (1, .hours), (5, .hours), (1, .days)] as [(Int, TimeUnit)] {
            for length in lengths {
                for quiet in hours {
                    for offset in [0.7, 44_321.2, 552_000] {
                        let clock = TestClock(), phone = FakeNotifications(clock)
                        clock.now = nine.addingTimeInterval(offset)
                        let d = draft(count, unit, for: length)
                        guard var r = try? d.reminder(editing: nil, now: clock.now) else { continue }
                        r.quiet = quiet
                        guard r.upcoming(at: clock.now) != nil else { continue }
                        let plan: SchedulePlan
                        switch planner.plan(r, now: clock.now, slotsUsedByOthers: 5) {
                        case .ready(let ready): plan = ready
                        case .needsChoice(let choice): plan = choice.limited!
                        }
                        let name = "\(count) \(unit) \(String(describing: length)) \(String(describing: quiet)) \(offset)"
                        XCTAssertLessThanOrEqual(plan.requests.count, 58, name)
                        var end = clock.now.addingTimeInterval(Double(min(r.intervalSeconds * 400, 50 * 86_400)))
                        for request in plan.requests { try await phone.add(request) }
                        // Nothing may fire after limited coverage either.
                        var last = end
                        if case .limited(let through) = plan.coverage { last = min(through, end); end = min(end, through.addingTimeInterval(3 * 86_400)) }
                        let fired = await phone.firings(through: end)
                        XCTAssertEqual(fired, r.occurrences(after: clock.now, limit: 5000).filter { $0 <= last }, name)
                    }
                }
            }
        }
    }
}
