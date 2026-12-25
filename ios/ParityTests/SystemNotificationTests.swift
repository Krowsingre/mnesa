import MnesaCore
import UserNotifications
import XCTest
@testable import Mnesa

/// The engine with the simulator's real Notification Center. Needs notifications to be allowed, so the tap-through tests run first.
final class SystemNotificationTests: XCTestCase {
    private let center = UNUserNotificationCenter.current()
    private let gateway = SystemNotifications()
    private var engine: ReminderEngine!

    override func setUp() async throws {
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
        result.allowsOldTiming = true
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
        XCTAssertEqual(Set(held.map(\.id)), Set(promised.map(\.id)), step)
        XCTAssertEqual(Set(held.map(\.fingerprint)), Set(promised.map(\.fingerprint)), step)
        XCTAssertLessThanOrEqual(held.count, 63, step)
    }

    func testTriggersFireOnTheExactDates() throws {
        let now = Date(), base = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        for seconds in [90, 5000, 90_000, 40_000_000] {
            let date = base.addingTimeInterval(Double(seconds))
            let trigger = try XCTUnwrap(SystemNotifications.trigger(.once(date)) as? UNCalendarNotificationTrigger)
            XCTAssertEqual(trigger.nextTriggerDate(), date)
        }
        for (count, unit) in [(15, TimeUnit.minutes), (10, .minutes), (3, .hours), (1, .days), (1, .weeks)] {
            var reminder = try draft(count, unit).reminder(editing: nil, now: now)
            reminder.nextDue -= 3 // Not a full interval away, as after a pause.
            guard case .ready(let plan) = SchedulePlanner().plan(reminder, now: now, slotsUsedByOthers: 0) else { return XCTFail("\(count) \(unit)") }
            let dates = plan.requests.compactMap { (SystemNotifications.trigger($0.trigger) as? UNCalendarNotificationTrigger)?.nextTriggerDate() }.sorted()
            XCTAssertEqual(dates, reminder.occurrences(after: now, limit: plan.requests.count), "\(count) \(unit)")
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
        let long = try await save(draft(30, .minutes, for: Span(36, .hours)))
        XCTAssertEqual(long.requests.count, 1)
        await check("long, with an end")
        let block = try await save(draft(2, .minutes, for: Span(1, .hours)))
        XCTAssertEqual(block.requests.count, 30)
        await check("an hour of minutes")
        try await engine.delete(block.reminder.id)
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
