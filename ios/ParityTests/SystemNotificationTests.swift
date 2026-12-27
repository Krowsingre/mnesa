import MnesaCore
import UserNotifications
import XCTest
@testable import Mnesa

/// The engine with the simulator's real Notification Center. Needs notifications to be allowed, so the tap-through tests run first.
final class SystemNotificationTests: XCTestCase {
    private let center = UNUserNotificationCenter.current()
    private let gateway = SystemNotifications()
    private var engine: ReminderEngine!
    private var lastCheck = Date()

    override func setUp() async throws {
        XCTAssertTrue(MnesaApp.gateway is NoNotifications, "The app around this test would change the same notifications")
        // Quiet permission needs no answer from anyone.
        if await !gateway.isAllowed() { _ = try await center.requestAuthorization(options: [.alert, .sound, .provisional]) }
        let isAllowed = await gateway.isAllowed()
        try XCTSkipUnless(isAllowed, "Notifications are not allowed in this simulator")
        await gateway.removePending(ids: gateway.pending().map(\.id))
        engine = ReminderEngine(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), gateway: gateway)
        await engine.start()
    }

    override func tearDown() async throws {
        await gateway.removePending(ids: gateway.pending().map(\.id))
    }

    private func draft(_ count: Int, _ unit: TimeUnit, for duration: Span? = nil) -> ReminderDraft {
        var result = ReminderDraft()
        result.title = "Real \(count) \(unit.rawValue)"
        result.intervalCount = count
        result.intervalUnit = unit
        result.hasDuration = duration != nil
        if let duration { result.durationCount = duration.count; result.durationUnit = duration.unit }
        return result
    }

    private func save(_ draft: ReminderDraft) async throws -> SchedulePlan {
        guard case .done(let plan) = try await engine.perform(.save(draft, editing: nil)) else { throw EngineError.noRoom }
        return plan
    }

    /// What iOS holds is exactly what the engine confirmed.
    private func check(_ step: String) async {
        let promised = await engine.records.flatMap { $0.current!.requests }
        let held = await gateway.pending()
        let names = Set(held.map(\.id)), expected = Set(promised.map(\.id))
        print("CHECK \(step): \(held.count) held, \(promised.count) promised, \(String(format: "%.1f", Date().timeIntervalSince(lastCheck))) s")
        lastCheck = Date()
        if names != expected {
            print("CHECK \(step): extra \(names.subtracting(expected).sorted()), missing \(expected.subtracting(names).sorted())")
            for _ in 0..<5 {
                try? await Task.sleep(for: .seconds(1))
                let again = Set(await gateway.pending().map(\.id))
                print("CHECK \(step) later: \(again.count) held, extra \(again.subtracting(expected).count), missing \(expected.subtracting(again).count)")
            }
        }
        XCTAssertTrue(names == expected, "\(step): iOS does not hold what was promised")
        XCTAssertTrue(Set(held.map(\.fingerprint)) == Set(promised.map(\.fingerprint)), "\(step): other contents")
        XCTAssertLessThanOrEqual(held.count, 63, step)
    }

    func testTriggersFireOnTheExactDates() throws {
        let now = Date(), base = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        for seconds in [90, 5000, 90_000, 40_000_000] {
            let date = base.addingTimeInterval(Double(seconds))
            let trigger = try XCTUnwrap(SystemNotifications.trigger(.once(date)) as? UNCalendarNotificationTrigger)
            XCTAssertEqual(trigger.nextTriggerDate(), date)
            let local = try XCTUnwrap(SystemNotifications.trigger(.once(date), followsClock: true) as? UNCalendarNotificationTrigger)
            XCTAssertEqual(local.nextTriggerDate(), date)
            XCTAssertNil(local.dateComponents.timeZone)
        }
        for (count, unit) in [(15, TimeUnit.minutes), (10, .minutes), (3, .hours), (1, .days), (1, .weeks)] {
            var reminder = try draft(count, unit).reminder(editing: nil, now: now)
            reminder.nextDue -= 3 // Not a full interval away, as after a pause.
            guard case .ready(let plan) = SchedulePlanner().plan(reminder, now: now, slotsUsedByOthers: 0) else { return XCTFail("\(count) \(unit)") }
            let dates = plan.requests.compactMap { (SystemNotifications.trigger($0.trigger) as? UNCalendarNotificationTrigger)?.nextTriggerDate() }.sorted()
            XCTAssertEqual(dates, reminder.occurrences(after: now, limit: plan.requests.count), "\(count) \(unit)")
        }
    }

    /// The requests of a long reminder with an end fire on all of its dates and on no others, by the simulator's own calendar.
    func testRequestsThatEndWithTheirWeek() throws {
        let now = Date()
        for (count, unit, days, hasQuiet) in [(1, TimeUnit.hours, 7, true), (1, .hours, 14, true), (1, .hours, 30, false), (10, .minutes, 2, false), (90, .minutes, 7, false)] {
            var d = draft(count, unit, for: Span(days, .days))
            d.hasQuiet = hasQuiet
            let reminder = try d.reminder(editing: nil, now: now), name = "\(count) \(unit) \(days)"
            guard case .ready(let plan) = SchedulePlanner().plan(reminder, now: now, slotsUsedByOthers: 0) else { return XCTFail(name) }
            XCTAssertEqual(plan.coverage, .complete, name)
            var dates: [Date] = []
            for request in plan.requests {
                let trigger = try XCTUnwrap(SystemNotifications.trigger(request.trigger, followsClock: request.followsClock == true) as? UNCalendarNotificationTrigger)
                var parts = trigger.dateComponents
                let calendar = parts.calendar ?? .current
                (parts.calendar, parts.timeZone) = (nil, nil)
                var from = now, own: [Date] = []
                while let next = calendar.nextDate(after: from, matching: parts, matchingPolicy: .nextTime) {
                    own.append(next)
                    from = next
                    if !trigger.repeats { break }
                }
                XCTAssertEqual(trigger.nextTriggerDate(), own.first, name)
                dates += own
            }
            print("CHECK \(name): \(plan.requests.count) requests, \(dates.count) alerts")
            XCTAssertEqual(dates.sorted(), reminder.occurrences(after: now, limit: 3000), name)
        }
    }

    func testEveryChangeReachesNotificationCenter() async throws {
        let simple = try await save(draft(30, .minutes))
        XCTAssertEqual(simple.requests.count, 1)
        await check("simple")
        _ = try await save(draft(1, .hours, for: Span(8, .hours)))
        await check("with a duration")
        var hours = draft(1, .hours)
        hours.hasQuiet = true
        let quick = try await save(hours)
        XCTAssertEqual(quick.requests.count, 16)
        await check("down time")
        // Too long to set at once: it takes the spare room and gives it back to the next reminder.
        let long = draft(7, .minutes, for: Span(12, .hours))
        guard case .needsChoice = try await engine.perform(.save(long, editing: nil)) else { return XCTFail("no choice") }
        guard case .done(let extended) = try await engine.perform(.save(long, editing: nil), resolution: .limitedCoverage) else { return XCTFail("not set") }
        XCTAssertEqual(extended.requests.count, 38)
        await check("extended")
        let block = try await save(draft(5, .minutes, for: Span(1, .hours)))
        XCTAssertEqual(block.requests.count, 12)
        await check("beside an extended one")
        try await engine.delete(block.reminder.id)
        await check("room given back")
        try await engine.delete(extended.reminder.id)
        // A week of hours with nights off, 112 alerts, in requests that end by themselves.
        var week = draft(1, .hours, for: Span(7, .days))
        week.hasQuiet = true
        let whole = try await save(week)
        XCTAssertEqual(whole.coverage, .complete)
        XCTAssertLessThanOrEqual(whole.requests.count, 38)
        await check("a week in full")
        try await engine.delete(whole.reminder.id)
        let uneven = try await save(draft(7, .minutes))
        await check("uneven")

        try await Task.sleep(for: .seconds(2))
        _ = try await engine.perform(.toggle(simple.reminder.id))
        await check("paused")
        _ = try await engine.perform(.toggle(simple.reminder.id))
        await check("resumed")
        _ = try await engine.perform(.toggle(uneven.reminder.id))
        guard case .needsChoice = try await engine.perform(.toggle(uneven.reminder.id)) else { return XCTFail("no choice") }
        await check("nothing changed while choosing")
        _ = try await engine.perform(.toggle(uneven.reminder.id), resolution: .limitedCoverage)
        await check("limited coverage")

        var edited = ReminderDraft(quick.reminder)
        edited.title = "Renamed"
        _ = try await engine.perform(.save(edited, editing: quick.reminder.id))
        await check("edited")
        let titles = await center.pendingNotificationRequests().filter { $0.identifier.contains(quick.reminder.id.uuidString) }.map(\.content.title)
        XCTAssertEqual(Set(titles), ["Renamed"])

        // A lost alert is put back.
        center.removePendingNotificationRequests(withIdentifiers: await engine.records[1].current!.requests.prefix(2).map(\.id))
        await engine.reconcile()
        await check("repaired")

        for record in await engine.records { try await engine.delete(record.id) }
        let left = await gateway.pending()
        XCTAssertEqual(left, [])
    }
}
