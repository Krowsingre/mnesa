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
            XCTAssertNotNil(record.lastError)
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
        let long = draft(10, .minutes, for: Span(380, .minutes))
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

    func testALimitedReminderLeavesRoomAndIsExtended() async throws {
        let rig = await Rig()
        let id = try await rig.save(draft(7, .minutes)).reminder.id
        rig.clock.now = at(4)
        _ = try await rig.engine.perform(.toggle(id))
        guard case .done(let plan) = try await rig.engine.perform(.toggle(id), resolution: .limitedCoverage) else { return XCTFail() }
        XCTAssertEqual(plan.requests.count, 48)
        try await rig.save(draft(5, .minutes))
        rig.clock.now = at(71)
        await rig.engine.reconcile()
        let record = await rig.engine.records[0]
        // The other reminder took one of the 48, and nothing it already had was removed.
        XCTAssertEqual(record.current?.coverage, .limited(through: at(7 * 57)))
        XCTAssertEqual(record.current?.requests.count, 47)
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

    func testALongReminderEndsExactlyOnceMnesaRuns() async throws {
        let rig = await Rig()
        let plan = try await rig.save(draft(30, .minutes, for: Span(36, .hours)))
        XCTAssertEqual(plan.coverage, .untilStopped)
        // Still too many left.
        rig.clock.now = at(5 * 30 + 1)
        await rig.engine.reconcile()
        var current = await rig.engine.records[0].current!
        XCTAssertEqual(current.coverage, .untilStopped)
        rig.clock.now = at(24 * 30 + 1)
        await rig.engine.reconcile()
        current = await rig.engine.records[0].current!
        let fired = await rig.phone.firings(through: at(5000)), highest = await rig.phone.highest
        XCTAssertEqual(current.coverage, .complete)
        XCTAssertEqual(fired, (25...72).map { at(Double($0) * 30) })
        XCTAssertLessThanOrEqual(highest, 64)
    }

    func testALongReminderIsStoppedAfterItsEnd() async throws {
        let rig = await Rig()
        try await rig.save(draft(30, .minutes, for: Span(36, .hours)))
        rig.clock.now = at(36 * 60 + 45)
        await rig.engine.reconcile()
        let ids = await rig.ids(), events = await rig.engine.history.events
        XCTAssertEqual(ids, [])
        XCTAssertEqual(events.first?.date, at(36 * 60))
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

    /// Minute alerts run for one hour at most, and end by themselves.
    func testMinuteBlock() async throws {
        var d = draft(1, .minutes)
        d.allowsOldTiming = false
        XCTAssertThrowsError(try d.reminder(editing: nil, now: nine)) { XCTAssertEqual($0 as? ReminderDraft.Problem, .minuteBlock) }
        d.setIntervalUnit(.minutes)
        XCTAssertEqual(d.duration, Span(1, .hours))
        d.intervalCount = 90
        d.durationCount = 2
        XCTAssertThrowsError(try d.reminder(editing: nil, now: nine)) { XCTAssertEqual($0 as? ReminderDraft.Problem, .minuteInterval) }
        d.intervalCount = 1
        XCTAssertThrowsError(try d.reminder(editing: nil, now: nine)) { XCTAssertEqual($0 as? ReminderDraft.Problem, .minuteBlock) }
        d.durationCount = 1
        // A reminder from 0.2 keeps its timing when only its text changes.
        var old = ReminderDraft(try reminder(30, .minutes))
        old.title = "New text"
        XCTAssertNoThrow(try old.reminder(editing: try reminder(30, .minutes), now: nine))

        let rig = await Rig()
        try await rig.save(draft(1, .hours))
        let plan = try await rig.save(d)
        XCTAssertEqual(plan.coverage, .complete)
        XCTAssertEqual(plan.requests.count, 60)
        // Reminders that need one slot still fit beside it. One that needs 16 is refused, and nothing is lost.
        try await rig.save(draft(2, .hours))
        try await rig.save(draft(3, .hours))
        var night = draft(1, .hours)
        night.hasQuiet = true
        do { try await rig.save(night); XCTFail() } catch { XCTAssertEqual(error as? EngineError, .noRoom) }
        let highest = await rig.phone.highest, held = await rig.phone.pending().count
        XCTAssertLessThanOrEqual(highest, 64)
        XCTAssertEqual(held, 63)
        try await rig.engine.delete(plan.reminder.id)
        let left = await rig.phone.pending().count
        XCTAssertEqual(left, 3)
        // With too little room Mnesa asks first, and sets what fits exactly on time.
        try await rig.save(night)
        guard case .needsChoice(let choice) = try await rig.engine.perform(.save(d, editing: nil)) else { return XCTFail() }
        XCTAssertNil(choice.restart)
        guard case .limited = choice.limited?.coverage else { return XCTFail() }
    }
}
