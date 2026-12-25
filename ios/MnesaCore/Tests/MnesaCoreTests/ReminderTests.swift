import XCTest
@testable import MnesaCore

final class ReminderTests: XCTestCase {
    func testAlertExactlyAtTheEndIsIncluded() throws {
        let r = try reminder(15, .minutes, for: Span(1, .hours))
        XCTAssertEqual(r.occurrences(after: nine, limit: 99), [at(15), at(30), at(45), at(60)])
        XCTAssertEqual(r.remainingCount(at: nine), 4)
        XCTAssertEqual(r.status(at: at(60)), .ended)
    }

    func testFinishingBetweenTheLastAlertAndTheEnd() throws {
        let r = try reminder(20, .minutes, for: Span(50, .minutes))
        XCTAssertEqual(r.occurrences(after: nine, limit: 99), [at(20), at(40)])
        XCTAssertNil(r.upcoming(at: at(41)))
        XCTAssertEqual(r.status(at: at(41)), .active)
        XCTAssertEqual(text.cardNext(r, now: at(41)), "Finishing")
        XCTAssertEqual(text.cardNext(r, now: at(50)), "Restart")
    }

    func testPauseFreezesTheTimeLeft() throws {
        let paused = try reminder(15, .minutes).paused(now: at(10))
        XCTAssertEqual(paused.pausedRemaining, 300)
        XCTAssertNil(paused.upcoming(at: at(20)))
        XCTAssertEqual(paused.resumed(now: at(25)).nextDue, at(30))
    }

    func testAFixedEndKeepsApproachingWhilePaused() throws {
        let paused = try reminder(15, .minutes, for: Span(1, .hours)).paused(now: at(10))
        XCTAssertEqual(paused.status(at: at(59)), .paused)
        XCTAssertEqual(paused.status(at: at(60)), .ended)
        XCTAssertEqual(paused.toggled(now: at(70)).occurrences(after: at(70), limit: 9), [at(85), at(100), at(115), at(130)])
    }

    func testMissedPeriodsAreSkipped() throws {
        let r = try reminder(7, .minutes)
        XCTAssertEqual(r.due(after: at(7)), at(14))
        XCTAssertEqual(r.due(after: at(7 * 1_000_000 + 1)), at(7 * 1_000_001))
        XCTAssertEqual(r.latestOccurrence(after: at(1), through: at(30)), at(28))
        XCTAssertNil(r.latestOccurrence(after: at(7), through: at(13)))
    }

    func testTextEditKeepsTheTiming() throws {
        let old = try reminder(60, .minutes)
        var d = ReminderDraft(old)
        d.title = "  Tea  "; d.intervalCount = 1; d.intervalUnit = .hours
        let new = try d.reminder(editing: old, now: at(10))
        XCTAssertEqual(new.title, "Tea")
        XCTAssertEqual(new.nextDue, old.nextDue)
        d.intervalCount = 2
        XCTAssertEqual(try d.reminder(editing: old, now: at(10)).nextDue, at(130))
    }

    func testEditingAPausedReminderKeepsItPaused() throws {
        let old = try reminder(30, .minutes).paused(now: at(10))
        var d = ReminderDraft(old)
        d.intervalCount = 45
        let new = try d.reminder(editing: old, now: at(20))
        XCTAssertTrue(new.isPaused)
        XCTAssertEqual(new.resumed(now: at(100)).nextDue, at(145))
    }

    func testValidation() {
        func problem(_ d: ReminderDraft) -> ReminderDraft.Problem? {
            do { try d.validate(); return nil } catch { return error as? ReminderDraft.Problem }
        }
        XCTAssertEqual(problem(draft(5, .minutes, title: "  ")), .missingTitle)
        XCTAssertEqual(problem(draft(0, .minutes)), .invalidInterval)
        XCTAssertEqual(problem(draft(.max, .weeks)), .invalidInterval)
        XCTAssertNil(problem(draft(3650, .days)))
        XCTAssertEqual(problem(draft(3651, .days)), .invalidInterval)
        XCTAssertEqual(problem(draft(2, .hours, for: Span(1, .hours))), .invalidDuration)
        XCTAssertNil(problem(draft(1, .hours, for: Span(60, .minutes))))
    }

    let text = ReminderText(uses24Hour: false, calendar: ClockMatch.gmt)

    func testWording() throws {
        XCTAssertEqual(ReminderText.every(Span(1, .hours)), "Every hour")
        XCTAssertEqual(ReminderText.every(Span(30, .minutes)), "Every 30 minutes")
        XCTAssertEqual(ReminderText.countdown(to: at(14.5), now: nine), "00:14:30")
        XCTAssertEqual(ReminderText.countdown(to: at(3 * 1440), now: nine), "3d 00h 00m")
        XCTAssertEqual(text.when(at(55), now: nine), "9:55 AM")
        XCTAssertEqual(text.when(at(1440), now: nine), "Tomorrow · 9:00 AM")
        XCTAssertEqual(text.when(at(3 * 1440), now: nine), "Dec 27 · 9:00 AM")
        XCTAssertEqual(ReminderText(uses24Hour: true, calendar: ClockMatch.gmt).time(at(300)), "14:00")
        XCTAssertEqual(text.scheduleHint(draft(15, .minutes, for: Span(1, .hours)), editing: nil, now: nine),
                       "First alert at 9:15 AM. Ends 10:00 AM. 4 total alerts.")
    }

    func testSortingAndHero() throws {
        var a = try reminder(30, .minutes), b = try reminder(10, .minutes), c = try reminder(5, .minutes)
        a.title = "alpha"; b.title = "Beta"; c.title = "Gamma"; b.createdAt = at(1)
        c = c.paused(now: nine)
        XCTAssertEqual([a, c, b].sorted(by: .nextUp, now: nine).map(\.title), ["Beta", "alpha", "Gamma"])
        XCTAssertEqual([c, b, a].sorted(by: .name, now: nine).map(\.title), ["alpha", "Beta", "Gamma"])
        XCTAssertEqual([a, b, c].sorted(by: .newest, now: nine).first?.title, "Beta")
        XCTAssertEqual([a, c, b].nextUp(now: nine)?.due, at(10))
        XCTAssertNil([c].nextUp(now: nine))
    }

    func testReturningToTheAppNeverCausesABurst() throws {
        let r = try reminder(1, .minutes)
        XCTAssertEqual([r].due(since: at(0.5), now: at(1)).count, 1)
        XCTAssertEqual([r].due(since: nine, now: at(30.5)).count, 0)
        var queue = InAppAlertQueue()
        for _ in 0..<5 { queue.add(InAppAlert(r)) }
        XCTAssertEqual(queue.waiting.count, 1)
        queue.remove(reminder: r.id)
        XCTAssertNil(queue.current)
    }

    func testHistoryKeepsOneEntryPerAlertAndStopsAtCoverage() throws {
        let r = try reminder(7, .minutes)
        let plan = SchedulePlanner().limited(r, now: nine, free: 3)!
        var log = HistoryLog()
        log.add(HistoryEvent(r, date: at(7), state: .presented))
        log.addRegistered(plan, after: nine, through: at(500), delivered: [DeliveredAlert(requestID: plan.requests[1].id, date: at(14))])
        XCTAssertEqual(log.events.map(\.date), [at(21), at(14), at(7)])
        XCTAssertEqual(log.events.map(\.state), [.unconfirmed, .observed, .presented])
        for i in 0..<100 { log.add(HistoryEvent(r, date: at(1000 + Double(i)), state: .observed)) }
        XCTAssertEqual(log.events.count, 60)
    }
}

final class QuietHoursTests: XCTestCase {
    /// Compared with a plain walk through every alert, across both clock changes of a year.
    func testDatesAndCountsAcrossClockChanges() throws {
        let zone = TimeZone(identifier: "America/New_York")!
        defer { QuietHours.phoneZone = { .current } }
        QuietHours.phoneZone = { zone }
        var local = Calendar(identifier: .gregorian)
        local.timeZone = zone
        for start in [Date(timeIntervalSince1970: 1_804_800_000), Date(timeIntervalSince1970: 1_825_300_000)] { // Before 14 March and 7 November 2027.
            for quiet in [QuietHours(start: 1380, end: 420), QuietHours(start: 60, end: 200), QuietHours(start: 0, end: 1439)] {
                for (count, unit) in [(7, .minutes), (60, .minutes), (5, .hours)] as [(Int, TimeUnit)] {
                    var r = try draft(count, unit, for: Span(12, .days)).reminder(editing: nil, now: start)
                    r.quiet = quiet
                    guard r.upcoming(at: start) != nil else { continue }
                    var expected: [Date] = [], date = r.nextDue
                    while date <= r.endsAt! {
                        let c = local.dateComponents([.hour, .minute], from: date), minute = c.hour! * 60 + c.minute!
                        let isQuiet = quiet.start < quiet.end ? (quiet.start..<quiet.end).contains(minute) : minute >= quiet.start || minute < quiet.end
                        if !isQuiet { expected.append(date) }
                        date += Double(r.intervalSeconds)
                    }
                    XCTAssertEqual(r.occurrences(after: start, limit: .max), expected, "\(quiet) \(count) \(unit)")
                    XCTAssertEqual(r.remainingCount(at: start), expected.count, "\(quiet) \(count) \(unit)")
                    XCTAssertEqual(r.latestOccurrence(after: start, through: r.endsAt!), expected.last)
                }
            }
        }
    }

    func testWording() throws {
        var d = draft(1, .hours, for: Span(36, .hours))
        d.hasQuiet = true
        var gmt = Calendar(identifier: .gregorian)
        gmt.timeZone = TimeZone(secondsFromGMT: 0)!
        let text = ReminderText(uses24Hour: false, calendar: gmt)
        XCTAssertEqual(text.quietHint(d, editing: nil, now: nine), "No alerts from 11:00 PM to 7:00 AM, every day. The duration keeps running.")
        XCTAssertEqual(text.scheduleHint(d, editing: nil, now: nine), "First alert at 10:00 AM. Ends Tomorrow · 9:00 PM. 28 total alerts.")
        d.intervalUnit = .minutes
        XCTAssertEqual(text.quietHint(d, editing: nil, now: nine), "With down time, choose an interval of 1, 2, 3, 4, 6, 8, 12 or 24 hours.")
        for hours in 1...24 {
            d.intervalCount = hours
            d.intervalUnit = .hours
            XCTAssertEqual((try? d.reminder(editing: nil, now: nine)) != nil, [1, 2, 3, 4, 6, 8, 12, 24].contains(hours), "\(hours)")
        }
        d.intervalCount = 1
        d.intervalUnit = .seconds
        XCTAssertEqual(text.scheduleHint(d, editing: nil, now: nine), "The shortest interval is 1 minute.")
    }
}
