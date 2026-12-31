import XCTest
@testable import MnesaCore

final class EngineTests: XCTestCase {
    func testSaveSurvivesARelaunch() async throws {
        var rig = await Rig()
        let plan = try await rig.save(draft(30, .minutes))
        await rig.relaunch()
        let records = await rig.engine.records
        XCTAssertEqual(records.map(\.current), [plan])
        let ids = await rig.ids()
        XCTAssertEqual(ids, Set(plan.requests.map(\.id)))
    }

    func testChoiceChangesNothingUntilAnswered() async throws {
        let rig = await Rig()
        let id = try await rig.save(draft(7, .minutes)).reminder.id
        rig.clock.now = at(4)
        let before = await rig.engine.records, held = await rig.ids()
        var edit = ReminderDraft(before[0].current!.reminder)
        edit.title = "Tea"
        guard case .needsChoice = try await rig.engine.perform(.save(edit, editing: id)) else { return XCTFail() }
        let after = await rig.engine.records, heldAfter = await rig.ids()
        XCTAssertEqual(before, after)
        XCTAssertEqual(held, heldAfter)
        let restarted = try await rig.save(edit, editing: id, .restartInterval)
        XCTAssertEqual(restarted.coverage, .endless)
        XCTAssertEqual(restarted.reminder.nextDue, at(11))
        let ids = await rig.ids()
        XCTAssertEqual(ids, Set(restarted.requests.map(\.id)))
    }

    func testIconAndBannerToAlertKeepTheSchedule() async throws {
        let rig = await Rig()
        let plan = try await rig.save(draft(7, .minutes))
        rig.clock.now = at(3)
        var edit = ReminderDraft(plan.reminder)
        edit.icon = .heart; edit.alert = .alert
        let edited = try await rig.save(edit, editing: plan.reminder.id)
        XCTAssertEqual(edited.requests, plan.requests)
        XCTAssertEqual(edited.reminder.icon, .heart)
    }

    func testPauseResumeAndDelete() async throws {
        let rig = await Rig()
        let id = try await rig.save(draft(15, .minutes)).reminder.id
        rig.clock.now = at(10)
        _ = try await rig.engine.perform(.toggle(id))
        var ids = await rig.ids()
        XCTAssertTrue(ids.isEmpty)
        rig.clock.now = at(25)
        _ = try await rig.engine.perform(.toggle(id))
        let fired = await rig.phone.firings(through: at(65))
        XCTAssertEqual(fired, [at(30), at(45), at(60)])
        try await rig.engine.delete(id)
        ids = await rig.ids()
        let records = await rig.engine.records
        XCTAssertTrue(ids.isEmpty && records.isEmpty)
    }

    func testRefusedOrLostRequestsRestoreTheOldSchedule() async throws {
        let rig = await Rig()
        let old = try await rig.save(draft(30, .minutes))
        let held = await rig.phone.pending()
        for lost in [false, true] {
            await rig.phone.set(failAfter: lost ? nil : 2, loseAfter: lost ? 2 : nil)
            do {
                try await rig.save(draft(15, .minutes, for: Span(2, .hours)), editing: old.reminder.id)
                XCTFail("should fail")
            } catch { XCTAssertEqual(error as? EngineError, .couldNotSchedule) }
            let now = await rig.phone.pending(), record = await rig.engine.records[0]
            XCTAssertEqual(now, held)
            XCTAssertEqual(record.current, old)
            XCTAssertNil(record.unfinished)
        }
        await rig.phone.set(failAfter: 0)
        do { try await rig.save(draft(5, .minutes)); XCTFail() } catch {}
        let count = await rig.engine.records.count
        XCTAssertEqual(count, 1)
    }

    func testAFailedWriteSchedulesNothing() async throws {
        let rig = await Rig()
        rig.files.failWrites = true
        do { try await rig.save(draft(5, .minutes)); XCTFail() } catch { XCTAssertEqual(error as? EngineError, .couldNotSave) }
        let ids = await rig.ids()
        XCTAssertTrue(ids.isEmpty)
    }

    /// Stops the app between registration and the confirming write, then opens it again.
    func testCrashAfterRegistrationFinishesTheChange() async throws {
        var rig = await Rig()
        let old = try await rig.save(draft(30, .minutes))
        rig.files.writesLeft = 2
        let new = try await rig.save(draft(20, .minutes), editing: old.reminder.id)
        rig.files.writesLeft = nil
        await rig.relaunch()
        let record = await rig.engine.records[0], ids = await rig.ids()
        XCTAssertEqual(record.current, new)
        XCTAssertNil(record.unfinished)
        XCTAssertEqual(ids, Set(new.requests.map(\.id)))
    }

    func testCrashDuringRegistrationGoesBack() async throws {
        var rig = await Rig()
        let old = try await rig.save(draft(30, .minutes))
        rig.files.writesLeft = 2
        _ = try await rig.save(draft(15, .minutes, for: Span(2, .hours)), editing: old.reminder.id)
        rig.files.writesLeft = nil
        // As if the app had stopped after three of eight, before the old one was removed.
        await rig.phone.drop { !["0", "1", "2"].contains($0.split(separator: ".").last!) }
        try await rig.phone.add(old.requests[0])
        await rig.relaunch()
        let record = await rig.engine.records[0], ids = await rig.ids()
        XCTAssertEqual(record.current, old)
        XCTAssertEqual(ids, Set(old.requests.map(\.id)))
    }

    func testTheSystemLimitIsNeverPassed() async throws {
        let rig = await Rig()
        var kept: [SchedulePlan] = []
        for _ in 0..<10 { kept.append(try await rig.save(draft(30, .minutes))) }
        let long = draft(7, .minutes, for: Span(266, .minutes))
        let big = try await rig.save(long)
        rig.clock.now = at(1)
        var edit = long
        edit.title = "Changed"
        let edited = try await rig.save(edit, editing: big.reminder.id)
        XCTAssertEqual(edited.requests.count, 38)
        let highest = await rig.phone.highest, ids = await rig.ids()
        XCTAssertLessThanOrEqual(highest, 64)
        XCTAssertTrue(kept.allSatisfy { ids.isSuperset(of: $0.requests.map(\.id)) })
        XCTAssertEqual(ids.count, 48)
        // A failure in the middle puts the reused requests back.
        await rig.phone.set(failAfter: 20)
        edit.title = "Again"
        let before = Set(await rig.phone.pending().map(\.fingerprint))
        do { try await rig.save(edit, editing: big.reminder.id); XCTFail() } catch {}
        await rig.phone.set(failAfter: nil)
        await rig.engine.reconcile()
        let after = Set(await rig.phone.pending().map(\.fingerprint))
        XCTAssertEqual(before, after)
    }

    /// 7 minutes with nights off: half of the room is promised, all of it is used.
    private func extended(_ rig: Rig, _ minutes: Int = 7, title: String = "Drink water") async throws -> SchedulePlan {
        var d = draft(minutes, .minutes, title: title)
        d.hasQuiet = true
        guard case .needsChoice(let choice) = try await rig.engine.perform(.save(d, editing: nil)) else { throw UnexpectedChoice() }
        XCTAssertNil(choice.restart)
        return try await rig.save(d, .limitedCoverage)
    }

    func testAnExtendedReminderUsesSpareRoomAndGivesItBack() async throws {
        let rig = await Rig()
        let plan = try await extended(rig)
        XCTAssertEqual(plan.requests.count, 63)
        XCTAssertEqual(plan.coverage, .limited(through: at(7 * 32)))
        // Nothing promised is lost, and the new one is set in full.
        let block = try await rig.save(draft(7, .minutes, for: Span(168, .minutes)))
        XCTAssertEqual(block.requests.count, 24)
        XCTAssertEqual(block.coverage, .complete)
        var record = await rig.engine.records[0].current!
        XCTAssertEqual(record.requests.count, 39)
        XCTAssertEqual(record.coverage, .limited(through: at(7 * 32)))
        // Too much for the unpromised half: asked, never taken.
        guard case .needsChoice = try await rig.engine.perform(.save(draft(7, .minutes, for: Span(84, .minutes)), editing: nil)) else { return XCTFail() }
        let after = await rig.engine.records[0].current!
        XCTAssertEqual(after, record)
        // The room comes back when the other reminder goes.
        try await rig.engine.delete(block.reminder.id)
        record = await rig.engine.records[0].current!
        XCTAssertEqual(record.requests.count, 63)
        let highest = await rig.phone.highest, held = await rig.ids()
        XCTAssertLessThanOrEqual(highest, 64)
        XCTAssertEqual(held, Set(record.requests.map(\.id)))
    }

    /// Whenever Mnesa runs, the schedule goes on exactly where it was.
    func testAnExtendedReminderIsToppedUpWithoutMoving() async throws {
        var rig = await Rig()
        let start = try await extended(rig).reminder
        for minute in stride(from: 60.0, through: 3 * 1440, by: 170) {
            rig.clock.now = at(minute)
            if minute.truncatingRemainder(dividingBy: 340) == 60 { await rig.relaunch() } else { await rig.engine.reconcile() }
            let ahead = await rig.engine.records[0].current!.requests.filter { $0.isExpected(at: at(minute)) }, held = await rig.ids()
            XCTAssertEqual(ahead.count, 63)
            XCTAssertEqual(held, Set(ahead.map(\.id)))
            let fired = await rig.phone.firings(through: .distantFuture)
            XCTAssertEqual(fired, start.occurrences(after: at(minute), limit: 63))
        }
    }

    func testTwoExtendedRemindersShareTheRoom() async throws {
        let rig = await Rig()
        _ = try await extended(rig)
        _ = try await extended(rig, 10)
        for step in 0..<12 {
            rig.clock.now = at(Double(step) * 95)
            await rig.engine.reconcile()
            let held = await rig.ids()
            XCTAssertEqual(held.count, 63)
        }
        // They run dry at about the same time.
        let last = await rig.engine.records.map { $0.current!.requests.last!.fireDate }
        XCTAssertLessThanOrEqual(abs(last[0].timeIntervalSince(last[1])), 600)
    }

    func testAnExtendedReminderEndsExactly() async throws {
        let rig = await Rig()
        let d = draft(7, .minutes, for: Span(96 * 7, .minutes))
        let plan = try await rig.save(d, .limitedCoverage)
        XCTAssertEqual(plan.requests.count, 63)
        rig.clock.now = at(40 * 7 + 1)
        await rig.engine.reconcile()
        let fired = await rig.phone.firings(through: .distantFuture)
        XCTAssertEqual(fired, (41...96).map { at(Double($0) * 7) })
        rig.clock.now = at(66 * 7)
        await rig.engine.reconcile()
        let coverage = await rig.engine.records[0].current!.coverage
        XCTAssertEqual(coverage, .complete)
    }

    /// The reminder embre made in 0.3: every hour for 7 days with nights off. It needed 112 alerts and was only promised 32.
    private func weekOfHours(_ rig: Rig, days: Int = 7) async throws -> ReminderDraft {
        // 26 December 2026, 18:13:40 in New York.
        rig.clock.now = Date(timeIntervalSince1970: 1_798_326_820.3)
        var d = draft(1, .hours, for: Span(days, .days))
        d.hasQuiet = true
        return d
    }

    func testAWeekWithNightsOffIsSetInFull() async throws {
        let usual = WeekMatch.phoneWeek
        defer { QuietHours.phoneZone = { .current }; WeekMatch.phoneWeek = usual }
        // Weeks that start on Sunday, on Monday with four days, and on Saturday.
        for (name, week) in [("America/New_York", (1, 1)), ("Europe/Paris", (2, 4)), ("GMT", (7, 1))] {
            let zone = TimeZone(identifier: name)!
            QuietHours.phoneZone = { zone }
            WeekMatch.phoneWeek = { week }
            let rig = await Rig()
            await rig.phone.set(keepsSpent: true)
            for (days, most) in [(7, 40), (10, 63), (14, 60), (21, 63)] {
                let plan = try await rig.save(try await weekOfHours(rig, days: days))
                XCTAssertEqual(plan.coverage, .complete)
                XCTAssertLessThanOrEqual(plan.requests.count, most)
                let fired = await rig.phone.firings(through: .distantFuture)
                XCTAssertEqual(fired.count, 16 * days)
                XCTAssertEqual(fired, plan.reminder.occurrences(after: rig.clock.now, limit: 1000))
                // It runs out by itself, with nothing left behind.
                rig.clock.now = plan.reminder.endsAt! + 120
                await rig.engine.reconcile()
                let left = await rig.ids()
                XCTAssertEqual(left, [])
                try await rig.engine.delete(plan.reminder.id)
            }
        }
    }

    /// One that 0.3 set in part is set in full the first time the new version opens.
    func testAnOlderLimitedScheduleIsCompleted() async throws {
        defer { QuietHours.phoneZone = { .current } }
        let zone = TimeZone(identifier: "America/New_York")!
        QuietHours.phoneZone = { zone }
        var rig = await Rig()
        let d = try await weekOfHours(rig)
        var r = try d.reminder(editing: nil, now: rig.clock.now)
        r.acceptsLimit = true
        let dates = r.occurrences(after: rig.clock.now, limit: 63)
        let requests = dates.enumerated().map { index, date in
            ScheduledRequest(id: "mnesa.\(r.id.uuidString).\(r.revision).\(index)", reminderID: r.id, content: NotificationContent(r), trigger: .once(date), followsClock: true)
        }
        for request in requests { try await rig.phone.add(request) }
        var book = ReminderBook()
        book.records = [ReminderRecord(id: r.id, current: SchedulePlan(reminder: r, requests: requests, coverage: .limited(through: dates[31]), zone: SchedulePlanner.zone(at: rig.clock.now)))]
        try FileStore<ReminderBook>(url: rig.folder.appendingPathComponent("reminders.json"), version: 1, files: rig.files).save(book)
        rig.clock.now += 5 * 3600
        await rig.relaunch()
        let plan = await rig.engine.records[0].current!, fired = await rig.phone.firings(through: .distantFuture), highest = await rig.phone.highest
        XCTAssertEqual(plan.coverage, .complete)
        XCTAssertEqual(fired, r.occurrences(after: rig.clock.now, limit: 1000))
        XCTAssertLessThanOrEqual(highest, 64)
    }

    /// A region that counts weeks differently would move the alerts to other weeks.
    func testANewRegionSetsTheWeeksAgain() async throws {
        let usual = WeekMatch.phoneWeek
        defer { WeekMatch.phoneWeek = usual }
        WeekMatch.phoneWeek = { (1, 1) }
        let rig = await Rig()
        let plan = try await rig.save(try await weekOfHours(rig))
        rig.clock.now += 86_400
        WeekMatch.phoneWeek = { (2, 4) }
        await rig.engine.reconcile()
        let now = await rig.engine.records[0].current!, fired = await rig.phone.firings(through: .distantFuture)
        XCTAssertEqual(now.coverage, .complete)
        XCTAssertEqual(fired, plan.reminder.occurrences(after: rig.clock.now, limit: 1000))
    }

    /// When the region's weeks do not suit the end, the alerts stay on the clock of home on a journey, until Mnesa runs again.
    func testWeeksOfOurOwnAreSetAgainAfterAJourney() async throws {
        let usual = WeekMatch.phoneWeek
        defer { QuietHours.phoneZone = { .current }; WeekMatch.phoneWeek = usual }
        WeekMatch.phoneWeek = { (4, 1) }
        let home = TimeZone(identifier: "America/New_York")!, away = TimeZone(identifier: "Europe/Paris")!
        QuietHours.phoneZone = { home }
        let rig = await Rig()
        let plan = try await rig.save(try await weekOfHours(rig)), before = await rig.phone.firings(through: .distantFuture)
        XCTAssertFalse(plan.isLocal)
        QuietHours.phoneZone = { away }
        let closed = await rig.phone.firings(through: .distantFuture)
        XCTAssertEqual(closed.count, before.count)
        await rig.engine.reconcile()
        let now = await rig.engine.records[0].current!, open = await rig.phone.firings(through: .distantFuture)
        XCTAssertEqual(now.coverage, .complete)
        XCTAssertEqual(open, now.reminder.occurrences(after: rig.clock.now, limit: 1000))
        XCTAssertTrue(open.allSatisfy { now.reminder.quiet!.period(around: $0) == nil })
    }

    /// Too long for the whole room: set weeks ahead, and further each time Mnesa runs.
    func testALongReminderIsSetWeeksAhead() async throws {
        defer { QuietHours.phoneZone = { .current } }
        let zone = TimeZone(identifier: "America/New_York")!
        QuietHours.phoneZone = { zone }
        let rig = await Rig()
        let d = try await weekOfHours(rig, days: 365)
        let start = rig.clock.now
        guard case .needsChoice(let choice) = try await rig.engine.perform(.save(d, editing: nil)), case .limited(let first)? = choice.limited?.coverage else { return XCTFail() }
        XCTAssertNil(choice.reach)
        XCTAssertGreaterThan(first, start + 7 * 86_400)
        let plan = try await rig.save(d, .limitedCoverage)
        // Through the clock change in March, looking in every few days.
        for day in stride(from: 4.0, through: 120, by: 4) {
            rig.clock.now = start + day * 86_400
            await rig.engine.reconcile()
            let now = await rig.engine.records[0].current!, fired = await rig.phone.firings(through: .distantFuture)
            guard case .limited(let through) = now.coverage else { return XCTFail() }
            XCTAssertGreaterThan(through, rig.clock.now + 6 * 86_400, "\(day)")
            XCTAssertEqual(fired, plan.reminder.occurrences(after: rig.clock.now, limit: 1000).filter { $0 <= through }, "\(day)")
        }
        let highest = await rig.phone.highest
        XCTAssertLessThanOrEqual(highest, 64)
    }

    /// What was agreed once is not asked again for a new text or after a pause.
    func testAnExtendedReminderIsAskedAboutOnce() async throws {
        let rig = await Rig()
        let first = try await extended(rig)
        rig.clock.now = at(3)
        var d = ReminderDraft(first.reminder)
        d.title = "Tea"
        let edited = try await rig.save(d, editing: first.reminder.id)
        XCTAssertEqual(edited.coverage, first.coverage)
        XCTAssertEqual(edited.requests.map(\.trigger), first.requests.map(\.trigger))
        XCTAssertEqual(Set(edited.requests.map(\.content.title)), ["Tea"])
        let held = await rig.ids()
        XCTAssertEqual(held, Set(edited.requests.map(\.id)))
        _ = try await rig.engine.perform(.toggle(first.reminder.id))
        rig.clock.now = at(9)
        guard case .done(let resumed) = try await rig.engine.perform(.toggle(first.reminder.id)) else { return XCTFail() }
        XCTAssertEqual(resumed.requests.first?.trigger, .once(at(13)))
        d.intervalCount = 8
        guard case .needsChoice = try await rig.engine.perform(.save(d, editing: first.reminder.id)) else { return XCTFail() }
        let highest = await rig.phone.highest
        XCTAssertLessThanOrEqual(highest, 64)
    }

    func testAFailedChangeGivesTheRoomBack() async throws {
        let rig = await Rig()
        let plan = try await extended(rig)
        await rig.phone.set(failAfter: 10)
        do { try await rig.save(draft(5, .minutes, for: Span(2, .hours))); XCTFail() } catch { XCTAssertEqual(error as? EngineError, .couldNotSchedule) }
        await rig.phone.set(failAfter: nil)
        await rig.engine.reconcile()
        let record = await rig.engine.records[0], held = await rig.ids()
        XCTAssertEqual(record.current?.coverage, plan.coverage)
        XCTAssertEqual(record.current?.requests.map(\.trigger), plan.requests.map(\.trigger))
        XCTAssertEqual(held, Set(record.current!.requests.map(\.id)))
    }

    /// When even the old alerts cannot be put back, Mnesa says so and keeps trying.
    func testALostScheduleIsReportedAndRepaired() async throws {
        let rig = await Rig()
        let old = try await rig.save(draft(7, .minutes, for: Span(336, .minutes)))
        XCTAssertEqual(old.requests.count, 48)
        var d = ReminderDraft(old.reminder)
        d.title = "New"
        await rig.phone.set(failAfter: 3)
        do { try await rig.save(d, editing: old.reminder.id); XCTFail() } catch { XCTAssertEqual(error as? EngineError, .scheduleLost) }
        var record = await rig.engine.records[0]
        XCTAssertEqual(record.current?.coverage, .failed)
        await rig.engine.clearErrors()
        record = await rig.engine.records[0]
        XCTAssertNotNil(record.lastError)
        await rig.phone.set(failAfter: nil)
        await rig.engine.reconcile()
        let fired = await rig.phone.firings(through: at(500))
        XCTAssertEqual(fired, (1...48).map { at(Double($0) * 7) })
    }

    func testPauseAndStopFromAnAlert() async throws {
        let rig = await Rig()
        let id = try await rig.save(draft(15, .minutes)).reminder.id
        rig.clock.now = at(16)
        for _ in 0..<2 { _ = try await rig.engine.perform(.pause(id)) }
        var reminder = await rig.engine.records[0].current!.reminder
        XCTAssertEqual(reminder.status(at: at(16)), .paused)
        for _ in 0..<2 { _ = try await rig.engine.perform(.stop(id)) }
        reminder = await rig.engine.records[0].current!.reminder
        XCTAssertEqual(reminder.status(at: at(16)), .ended)
        let held = await rig.ids()
        XCTAssertEqual(held, [])
        _ = try await rig.engine.perform(.toggle(id))
        let fired = await rig.phone.firings(through: at(50))
        XCTAssertEqual(fired, [at(31), at(46)])
    }

    /// Many random changes: nothing accepted moves, disappears or is added, and iOS never holds too much.
    func testRandomUseKeepsEveryPromise() async throws {
        struct Random: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 31) }
        }
        for seed in 1...12 as ClosedRange<UInt64> {
            var random = Random(state: seed), rig = await Rig()
            for _ in 0..<60 {
                let before = await rig.engine.records.map { $0.current! }
                rig.clock.now += Double(Int.random(in: 20...20_000, using: &random))
                switch Int.random(in: 0..<10, using: &random) {
                case 0..<5 where before.count < 9:
                    var d = draft([1, 5, 7, 10, 15, 30, 45, 60, 90, 120, 480].randomElement(using: &random)!, .minutes)
                    if Bool.random(using: &random) { d.hasDuration = true; d.durationCount = [2, 5, 24, 200].randomElement(using: &random)!; d.durationUnit = .hours }
                    d.hasQuiet = Int.random(in: 0..<3, using: &random) == 0
                    _ = try? await rig.engine.perform(.save(d, editing: nil), resolution: .limitedCoverage)
                case 5..<8:
                    if let id = before.randomElement(using: &random)?.reminder.id { _ = try? await rig.engine.perform(.toggle(id), resolution: .limitedCoverage) }
                case 8:
                    if let id = before.randomElement(using: &random)?.reminder.id { try await rig.engine.delete(id) }
                default: await rig.relaunch()
                }
                let now = rig.clock.now, records = await rig.engine.records, held = await rig.ids()
                XCTAssertEqual(held, Set(records.flatMap { $0.current!.requests.filter { $0.isExpected(at: now) }.map(\.id) }), "\(seed)")
                for record in records {
                    let plan = record.current!
                    // Nobody's promise got shorter because of someone else.
                    if let old = before.first(where: { $0.reminder == plan.reminder }), case .limited(let was) = old.coverage, was > now {
                        if case .limited(let through) = plan.coverage { XCTAssertGreaterThanOrEqual(through, was, "\(seed)") }
                    }
                    guard plan.reminder.status(at: now) == .active, plan.coverage != .none else { continue }
                    let own = FakeNotifications(rig.clock)
                    for item in await rig.phone.requests where item.request.reminderID == plan.reminder.id { await own.put(item.request, item.added) }
                    let end = plan.requests.map(\.fireDate).max()!, fired = await own.firings(through: end > now ? end : now + 2 * 86_400)
                    XCTAssertEqual(fired, plan.reminder.occurrences(after: now, limit: 3000).filter { $0 <= (end > now ? end : now + 2 * 86_400) }, "\(seed) \(plan.coverage)")
                }
            }
            let highest = await rig.phone.highest
            XCTAssertLessThanOrEqual(highest, 64)
        }
    }

    func testMissingRequestsAreRepaired() async throws {
        let rig = await Rig()
        var quiet = draft(1, .hours)
        quiet.hasQuiet = true
        let clockPlan = try await rig.save(quiet)
        let finite = try await rig.save(draft(15, .minutes, for: Span(2, .hours)))
        await rig.phone.drop { $0.hasSuffix(".1") }
        await rig.engine.reconcile()
        let ids = await rig.ids()
        XCTAssertEqual(ids, Set((clockPlan.requests + finite.requests).map(\.id)))
    }

    func testDamagedRemindersNeverDeleteAlerts() async throws {
        var rig = await Rig()
        try await rig.save(draft(30, .minutes))
        let held = await rig.ids()
        for name in ["reminders.json", "reminders.json.previous"] {
            try Data("junk".utf8).write(to: rig.folder.appendingPathComponent(name))
        }
        await rig.relaunch()
        let state = await rig.engine.storage
        XCTAssertEqual(state, .damaged)
        await rig.relaunch()
        try await rig.save(draft(5, .minutes))
        await rig.relaunch()
        var ids = await rig.ids()
        XCTAssertTrue(ids.isSuperset(of: held))
        await rig.engine.removeUnknownAlerts()
        ids = await rig.ids()
        XCTAssertTrue(ids.isDisjoint(with: held))
        XCTAssertEqual(ids.count, 1)
    }

    func testDamagedHistoryLeavesReminders() async throws {
        var rig = await Rig()
        try await rig.save(draft(30, .minutes))
        await rig.engine.addToHistory(HistoryEvent(reminderID: nil, title: "a", message: "", alert: .banner, date: nine, state: .preview))
        try Data("junk".utf8).write(to: rig.folder.appendingPathComponent("history.json"))
        await rig.relaunch()
        let count = await rig.engine.records.count, state = await rig.engine.storage
        XCTAssertEqual(count, 1)
        XCTAssertEqual(state, .ready)
    }

    func testStraysAreRemovedAndOtherAppsRequestsAreNot() async throws {
        let rig = await Rig()
        let plan = try await rig.save(draft(30, .minutes))
        var stray = plan.requests[0]
        stray.id = "mnesa.old.0"
        try await rig.phone.add(stray)
        stray.id = "other"
        try await rig.phone.add(stray)
        await rig.engine.reconcile()
        let ids = await rig.ids()
        XCTAssertEqual(ids, [plan.requests[0].id, "other"])
    }

    func testPermission() async throws {
        let rig = await Rig()
        await rig.phone.set(allowed: false)
        let plan = try await rig.save(draft(30, .minutes))
        XCTAssertEqual(plan.coverage, .notAllowed)
        await rig.phone.set(allowed: true)
        rig.clock.now = at(10)
        await rig.engine.reconcile()
        let record = await rig.engine.records[0], fired = await rig.phone.firings(through: at(65))
        XCTAssertEqual(record.current?.coverage, .endless)
        XCTAssertEqual(fired, [at(30), at(60)])
    }

    func testOneMissingReminderDoesNotBlockChangesToOthers() async throws {
        let rig = await Rig()
        let lost = try await rig.save(draft(30, .minutes)), other = try await rig.save(draft(20, .minutes))
        await rig.phone.drop { $0 == lost.requests[0].id }
        _ = try await rig.engine.perform(.toggle(other.reminder.id))
        let record = await rig.engine.records[1]
        XCTAssertTrue(record.current!.reminder.isPaused)
    }

    func testSimultaneousChangesTakeTurns() async throws {
        let rig = await Rig()
        await withThrowingTaskGroup(of: Void.self) { group in
            for i in 1...20 { group.addTask { try await rig.save(draft(i, .minutes)) } }
        }
        let records = await rig.engine.records, ids = await rig.ids()
        XCTAssertEqual(records.count, 20)
        XCTAssertEqual(ids, Set(records.flatMap { $0.current!.requests.map(\.id) }))
    }

    func testAlertsBeforeAPauseReachHistory() async throws {
        let rig = await Rig()
        let plan = try await rig.save(draft(5, .minutes))
        rig.clock.now = at(12)
        await rig.phone.deliver(plan.requests[0].id, at(10))
        _ = try await rig.engine.perform(.toggle(plan.reminder.id))
        rig.clock.now = at(60)
        await rig.engine.reconcile()
        let events = await rig.engine.history.events
        XCTAssertEqual(events.map(\.date), [at(10), at(5)])
        XCTAssertEqual(events.map(\.state), [.observed, .unconfirmed])
    }

    func testClearedHistoryStaysCleared() async throws {
        var rig = await Rig()
        let plan = try await rig.save(draft(30, .minutes)), id = plan.requests[0].id
        rig.clock.now = at(65)
        await rig.phone.deliver(id, at(60))
        await rig.engine.reconcile()
        let before = await rig.engine.history.events
        XCTAssertEqual(before.map(\.date), [at(60), at(30)])
        try await rig.engine.clearHistory()
        // The alert is still in Notification Center, and can still be tapped.
        await rig.engine.reconcile()
        await rig.engine.confirm(DeliveredAlert(requestID: id, date: at(60)))
        let cleared = await rig.engine.history.events
        XCTAssertEqual(cleared, [])
        let previous = try String(contentsOf: rig.folder.appendingPathComponent("history.json.previous"), encoding: .utf8)
        XCTAssertFalse(previous.contains(plan.reminder.title))
        rig.engine = ReminderEngine(directory: rig.folder, files: rig.files, gateway: rig.phone, clock: { [clock = rig.clock] in clock.now })
        rig.clock.now = at(91)
        await rig.engine.start()
        let events = await rig.engine.history.events
        XCTAssertEqual(events.map(\.date), [at(90)])
    }

    func testHistorySavedBeforeItCouldBeClearedStillOpens() throws {
        let old = #"{"events":[{"id":"6F1E3C52-7E0C-4B0E-9B57-2F3C4B8A9D10","title":"Tea","message":"","alert":"banner","date":0,"state":"preview"}]}"#
        XCTAssertNoThrow(try JSONDecoder().decode(HistoryLog.self, from: Data(old.utf8)))
    }

    func testAskingForPermissionDoesNotShiftTheSchedule() async throws {
        let rig = await Rig()
        await rig.phone.set(answer: (true, 25))
        do { try await rig.save(draft(30, .minutes, title: " ")); XCTFail("saved without a title") } catch {}
        let early = await rig.phone.questions
        XCTAssertEqual(early, 0)
        let plan = try await rig.save(draft(30, .minutes))
        let fired = await rig.phone.firings(through: at(31))
        XCTAssertEqual(plan.coverage, .endless)
        XCTAssertEqual(plan.reminder.nextDue, nine.addingTimeInterval(1825))
        XCTAssertEqual(fired, [plan.reminder.nextDue])
    }

    func testRefusedPermissionKeepsTheReminder() async throws {
        let rig = await Rig()
        await rig.phone.set(answer: (false, 2))
        let plan = try await rig.save(draft(30, .minutes))
        rig.clock.now = at(65)
        await rig.engine.reconcile()
        let events = await rig.engine.history.events
        XCTAssertEqual(plan.coverage, .notAllowed)
        XCTAssertEqual(events, [])
    }

    func testATappedAlertIsConfirmed() async throws {
        var rig = await Rig()
        let plan = try await rig.save(draft(30, .minutes)), id = plan.requests[0].id
        rig.clock.now = at(65)
        await rig.engine.reconcile()
        await rig.engine.confirm(DeliveredAlert(requestID: id, date: at(60).addingTimeInterval(0.4)))
        // The tap can also arrive before the files are read.
        rig.engine = ReminderEngine(directory: rig.folder, files: rig.files, gateway: rig.phone, clock: { [clock = rig.clock] in clock.now })
        rig.clock.now = at(91)
        await rig.engine.confirm(DeliveredAlert(requestID: id, date: at(90)))
        await rig.engine.start()
        let events = await rig.engine.history.events
        XCTAssertEqual(events.map(\.date), [at(90), at(60), at(30)])
        XCTAssertEqual(events.map(\.state), [.observed, .observed, .unconfirmed])
    }

    func testALimitedReminderBecomesEndlessWhenItIsDue() async throws {
        let rig = await Rig()
        let first = try await rig.save(draft(7, .minutes))
        rig.clock.now = at(4)
        _ = try await rig.engine.perform(.toggle(first.reminder.id))
        _ = try await rig.engine.perform(.toggle(first.reminder.id), resolution: .limitedCoverage)
        await rig.engine.repeatIfPossible(first.reminder.id)
        var plan = await rig.engine.records[0].current!
        guard case .limited = plan.coverage else { return XCTFail("\(plan.coverage)") }
        rig.clock.now = at(7).addingTimeInterval(0.01)
        await rig.engine.repeatIfPossible(first.reminder.id)
        plan = await rig.engine.records[0].current!
        let ids = await rig.ids(), fired = await rig.phone.firings(through: at(22)), highest = await rig.phone.highest
        XCTAssertEqual(plan.coverage, .endless)
        XCTAssertEqual(ids, Set(plan.requests.map(\.id)))
        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(fired, [at(14), at(21)])
        XCTAssertLessThanOrEqual(highest, 64)
    }

    func testQuietHoursFollowTheTimeZone() async throws {
        defer { QuietHours.phoneZone = { .current } }
        QuietHours.phoneZone = { TimeZone(identifier: "America/New_York")! }
        let rig = await Rig()
        var d = draft(1, .hours)
        d.hasQuiet = true
        try await rig.save(d) // 4 AM in New York. Silent until 7 AM.
        var fired = await rig.phone.firings(through: at(28 * 60))
        XCTAssertEqual(fired, (3...18).map { at(Double($0) * 60) } + [at(27 * 60), at(28 * 60)])
        QuietHours.phoneZone = { TimeZone(identifier: "Europe/Paris")! }
        await rig.engine.reconcile() // 10 AM in Paris. Silent from 11 PM.
        fired = await rig.phone.firings(through: at(23 * 60))
        XCTAssertEqual(fired, (1...12).map { at(Double($0) * 60) } + [at(21 * 60), at(22 * 60), at(23 * 60)])
    }

    func testChangingQuietHoursKeepsTheTiming() async throws {
        let rig = await Rig()
        let first = try await rig.save(draft(1, .hours))
        rig.clock.now = at(20)
        var d = ReminderDraft(first.reminder)
        d.hasQuiet = true
        d.quiet = QuietHours(start: 11 * 60, end: 13 * 60)
        try await rig.save(d, editing: first.reminder.id)
        let fired = await rig.phone.firings(through: at(300))
        // 11 and 12 are skipped, 1 PM is not.
        XCTAssertEqual(fired, [at(60), at(240), at(300)])
        rig.clock.now = at(245)
        await rig.engine.reconcile()
        let events = await rig.engine.history.events
        XCTAssertEqual(events.map(\.date), [at(240), at(60)])
        d.quiet.end = d.quiet.start
        do { try await rig.save(d, editing: first.reminder.id); XCTFail() } catch { XCTAssertEqual(error as? EngineError, .invalid(.emptyQuiet)) }
        d.intervalUnit = .days
        d.quiet = QuietHours(start: 780, end: 800)
        do { try await rig.save(d, editing: first.reminder.id); XCTFail() } catch { XCTAssertEqual(error as? EngineError, .invalid(.alwaysQuiet)) }
    }

    func testTheShortestIntervalIsOneMinute() throws {
        XCTAssertThrowsError(try draft(59, .seconds).reminder(editing: nil, now: nine))
        // One from an earlier version keeps its timing, and its text can change.
        var old = try reminder(1, .minutes)
        old.interval = Span(20, .seconds)
        old.nextDue = nine.addingTimeInterval(20)
        var d = ReminderDraft(old)
        d.title = "New"
        let edited = try d.reminder(editing: old, now: nine)
        XCTAssertEqual(edited.nextDue, old.nextDue)
        d.intervalCount = 30
        XCTAssertThrowsError(try d.reminder(editing: old, now: nine))
    }

    /// With Mnesa closed through both clock changes, nothing arrives in the down time, and the reminder's own dates follow.
    func testClockChangesNeverReachTheDownTime() async throws {
        defer { QuietHours.phoneZone = { .current } }
        let zone = TimeZone(identifier: "America/New_York")!
        QuietHours.phoneZone = { zone }
        for start in [1_804_950_000.0, 1_825_600_000] { // Days before 14 March and 7 November 2027.
            for hours in [1, 2, 8] {
                let rig = await Rig()
                rig.clock.now = Date(timeIntervalSince1970: start)
                var d = draft(hours, .hours)
                d.hasQuiet = true
                let plan = try await rig.save(d)
                let fired = await rig.phone.firings(through: rig.clock.now + 12 * 86_400)
                XCTAssertTrue(fired.allSatisfy { d.quiet.period(around: $0) == nil }, "\(hours)")
                rig.clock.now += 10 * 86_400
                await rig.engine.reconcile()
                let now = rig.clock.now, record = await rig.engine.records[0].current!
                XCTAssertEqual(record.requests, plan.requests)
                XCTAssertEqual(record.reminder.occurrences(after: now, limit: 40).filter { $0 <= now + 86_400 }, fired.filter { $0 > now && $0 <= now + 86_400 }, "\(hours)")
            }
        }
    }

    /// Alerts set one by one keep their time on the phone's clock while Mnesa is closed. When it runs again, the interval and the end are exact.
    func testAJourneyNeverReachesTheDownTime() async throws {
        defer { QuietHours.phoneZone = { .current } }
        let home = TimeZone(identifier: "America/New_York")!
        for away in ["America/Los_Angeles", "Europe/Paris"].map({ TimeZone(identifier: $0)! }) {
            for length in [Span(2, .days), Span(6, .days)] {
                QuietHours.phoneZone = { home }
                let rig = await Rig()
                var d = draft(1, .hours, for: length)
                d.hasQuiet = true
                let plan = try await rig.save(d, .limitedCoverage)
                rig.clock.now += 3600 * 5 + 60
                await rig.engine.reconcile()
                QuietHours.phoneZone = { away }
                let closed = await rig.phone.firings(through: .distantFuture)
                XCTAssertFalse(closed.isEmpty)
                XCTAssertTrue(closed.allSatisfy { d.quiet.period(around: $0) == nil }, away.identifier)
                await rig.engine.reconcile()
                let record = await rig.engine.records[0].current!, open = await rig.phone.firings(through: .distantFuture), held = await rig.ids()
                XCTAssertEqual(open, record.reminder.occurrences(after: rig.clock.now, limit: open.count))
                XCTAssertTrue(open.allSatisfy { d.quiet.period(around: $0) == nil })
                XCTAssertEqual(record.reminder.nextDue, plan.reminder.nextDue)
                XCTAssertEqual(record.reminder.endsAt, plan.reminder.endsAt)
                XCTAssertEqual(held, Set(record.requests.map(\.id)))
            }
        }
    }

    /// Setting a reminder again without anyone asking also stays under the limit.
    func testPermissionThatComesBackTakesNothingFromOthers() async throws {
        let rig = await Rig()
        let long = try await extended(rig)
        await rig.phone.set(allowed: false)
        var hourly = draft(1, .hours)
        hourly.hasQuiet = true
        try await rig.save(hourly)
        await rig.phone.set(allowed: true)
        await rig.engine.reconcile()
        let highest = await rig.phone.highest, held = await rig.ids(), records = await rig.engine.records
        XCTAssertLessThanOrEqual(highest, 64)
        XCTAssertEqual(records[0].current?.coverage, long.coverage)
        XCTAssertEqual(records[1].current?.coverage, .endless)
        XCTAssertEqual(held, Set(records.flatMap { $0.current!.requests.map(\.id) }))
    }
}
