import Foundation

public struct ReminderRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The last confirmed schedule. Nil only while a new reminder is being registered.
    public var current: SchedulePlan?
    /// A change that was started and not yet confirmed.
    public var unfinished: SchedulePlan?
    public var isDeleting = false
    public var lastChecked: Date?
    public var lastError: String?
}

public struct ReminderBook: Codable, Equatable, Sendable {
    public var records: [ReminderRecord] = []
    /// Set after damaged data. iOS may hold alerts whose reminders were lost, and Mnesa must not delete them unasked.
    public var mayMissReminders = false
    public init() {}
}

public enum ReminderChange: Equatable, Sendable {
    case save(ReminderDraft, editing: UUID?)
    case toggle(UUID)
    case pause(UUID)
    case stop(UUID)
}

public enum ScheduleResolution: Sendable {
    /// Do exactly what was asked, or come back with a choice.
    case ask
    case restartInterval
    case limitedCoverage
}

public enum ChangeResult: Equatable, Sendable {
    case done(SchedulePlan)
    case needsChoice(ScheduleChoice)
}

public enum EngineError: Error, Equatable, Sendable {
    case invalid(ReminderDraft.Problem)
    case notFound
    case couldNotSave
    case couldNotSchedule
    /// The change failed and the schedule before it could not be put back completely.
    case scheduleLost
    case noRoom
    case storageLocked

    public var message: String {
        switch self {
        case .invalid(let problem): problem.message
        case .notFound: "This reminder no longer exists."
        case .couldNotSave: "Mnesa could not save this change. Nothing was changed."
        case .couldNotSchedule: "Your iPhone did not accept this schedule. Nothing was changed."
        case .scheduleLost: "Your iPhone did not accept this schedule, and some earlier alerts of this reminder are missing. Open Mnesa again to retry."
        case .noRoom: "Your other reminders leave no room for this one. Pause or shorten one of them first."
        case .storageLocked: "Unlock your iPhone, then open Mnesa again."
        }
    }
}

public enum StorageState: Equatable, Sendable { case ready, recovered, damaged, locked }

/// Everything the app shows, read at one moment. A higher number is newer.
public struct EngineSnapshot: Sendable {
    public var number: Int
    public var records: [ReminderRecord]
    public var history: [HistoryEvent]
    public var isAllowed: Bool
}

/// Owns every reminder. Changes run one at a time: saved first, then registered, checked and confirmed.
public actor ReminderEngine {
    private let store: FileStore<ReminderBook>
    private let historyStore: FileStore<HistoryLog>
    private let gateway: any NotificationGateway
    private let planner = SchedulePlanner()
    private let clock: @Sendable () -> Date

    private var book = ReminderBook()
    public private(set) var history = HistoryLog()
    public private(set) var storage = StorageState.locked

    /// Alerts the person opened, which Notification Center no longer lists.
    private var tapped: [DeliveredAlert] = []
    private var hasLoaded = false
    private var snapshots = 0
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(directory: URL, files: any FileAccess = DiskFiles(), gateway: any NotificationGateway, clock: @escaping @Sendable () -> Date = { Date() }) {
        store = FileStore(url: directory.appendingPathComponent("reminders.json"), version: 1, files: files)
        historyStore = FileStore(url: directory.appendingPathComponent("history.json"), version: 1, files: files)
        self.gateway = gateway
        self.clock = clock
    }

    /// Confirmed reminders, oldest first.
    public var records: [ReminderRecord] { book.records.filter { $0.current != nil && !$0.isDeleting } }

    public var isAllowed: Bool { get async { await gateway.isAllowed() } }

    public func snapshot() async -> EngineSnapshot {
        let allowed = await gateway.isAllowed()
        // Nothing below waits, so the parts belong together.
        snapshots += 1
        return EngineSnapshot(number: snapshots, records: records, history: history.events, isAllowed: allowed)
    }

    // MARK: Loading

    /// Reads the files and settles anything a crash left unfinished. Later calls only check the schedule.
    public func start() async {
        await exclusively {
            if self.hasLoaded { return await self.reconcileNow() }
            switch self.store.load() {
            case .empty: self.storage = .ready
            case .loaded(let book): self.book = book.withoutDuplicates; self.storage = .ready
            case .recovered(let book):
                self.book = book.withoutDuplicates
                self.book.mayMissReminders = true
                self.storage = .recovered
            case .damaged:
                self.book.mayMissReminders = true
                self.storage = .damaged
            case .locked: self.storage = .locked
            }
            switch self.historyStore.load() {
            case .loaded(let log), .recovered(let log): self.history = log
            case .empty, .damaged, .locked: break
            }
            self.hasLoaded = self.storage != .locked
            if self.hasLoaded { await self.reconcileNow() }
        }
    }

    // MARK: Changes

    public func perform(_ change: ReminderChange, resolution: ScheduleResolution = .ask) async throws -> ChangeResult {
        try await exclusively { try await self.performNow(change, resolution) }
    }

    private func performNow(_ change: ReminderChange, _ resolution: ScheduleResolution) async throws -> ChangeResult {
        guard storage != .locked else { throw EngineError.storageLocked }
        // Asked only for a change that will be saved, and before the clock is read, because answering takes time.
        if case .save(let draft, _) = change, (try? draft.reminder(editing: nil, now: clock())) != nil { await gateway.askIfNeeded() }
        // The old schedule's alerts are listed before the schedule changes.
        await updateHistory()
        let now = clock()
        let old: ReminderRecord?
        var reminder: Reminder
        switch change {
        case .save(let draft, let id):
            old = try id.map(record)
            do { reminder = try draft.reminder(editing: old?.current?.reminder, now: now) }
            catch let problem as ReminderDraft.Problem { throw EngineError.invalid(problem) }
            // An icon change, or Banner to Alert, does not touch what iOS holds.
            if let plan = old?.current, plan.coverage != .notAllowed, plan.coverage != .failed, plan.reminder.quiet == reminder.quiet, plan.requests.first?.content ?? NotificationContent(reminder) == NotificationContent(reminder),
               !draft.changesTiming(of: plan.reminder, now: now) {
                return .done(try replaceWithoutScheduling(old!, SchedulePlan(reminder: reminder, requests: plan.requests, coverage: plan.coverage, zone: plan.zone)))
            }
        case .toggle(let id):
            old = try record(id)
            reminder = old!.current!.reminder.toggled(now: now)
        case .pause(let id):
            old = try record(id)
            guard old!.current!.reminder.status(at: now) == .active else { return .done(old!.current!) }
            reminder = old!.current!.reminder.paused(now: now)
        case .stop(let id):
            old = try record(id)
            guard old!.current!.reminder.status(at: now) != .ended else { return .done(old!.current!) }
            reminder = old!.current!.reminder.stopped(now: now)
        }
        if resolution == .restartInterval { reminder.restartInterval(now: now) }

        guard reminder.upcoming(at: now) != nil, await gateway.isAllowed() else {
            let coverage: Coverage = reminder.upcoming(at: now) == nil ? .none : .notAllowed
            return .done(try await apply(old, to: SchedulePlan(reminder: reminder, requests: [], coverage: coverage)))
        }
        let used = await slotsUsed(except: reminder.id, now: now)
        // Changing only the text must not shorten what was promised.
        let promised = old?.current.map { $0.reminder.nextDue == reminder.nextDue ? $0.needed(at: now).count : 0 } ?? 0
        switch planner.plan(reminder, now: now, slotsUsedByOthers: used, keeping: promised) {
        case .ready(let plan):
            return .done(try await apply(old, to: plan))
        case .needsChoice(let choice):
            guard choice.limited != nil || choice.restart != nil else { throw EngineError.noRoom }
            // Agreed once is enough, unless restarting the interval would do better.
            let isAgreed = resolution == .limitedCoverage || reminder.acceptsLimit == true && choice.restart == nil
            guard isAgreed, var plan = choice.limited else { return .needsChoice(choice) }
            plan.reminder.acceptsLimit = true
            return .done(try await apply(old, to: plan))
        }
    }

    /// Commits a change, then deals out the room that is left, also when the change failed.
    private func apply(_ old: ReminderRecord?, to target: SchedulePlan) async throws -> SchedulePlan {
        let result: Result<SchedulePlan, any Error>
        do { result = .success(try await commit(target, replacing: old)) } catch { result = .failure(error) }
        await shareRoom()
        try? store.save(book)
        let plan = try result.get()
        return book.records.first { $0.id == plan.reminder.id }?.current ?? plan
    }

    /// Right when an alert is due, a reminder that takes several requests can go back to a single repeating one without moving.
    public func repeatIfPossible(_ id: UUID) async {
        await exclusively {
            let now = self.clock()
            guard self.storage != .locked, let old = try? self.record(id), var reminder = old.current?.reminder,
                  reminder.endsAt == nil, reminder.quiet == nil, old.current!.requests.count > 1, await self.gateway.isAllowed() else { return }
            reminder.revision += 1
            guard case .ready(let plan) = self.planner.plan(reminder, now: now, slotsUsedByOthers: await self.slotsUsed(except: id, now: now)),
                  plan.requests.count == 1 else { return }
            // If this fails, the old schedule is still there.
            _ = try? await self.apply(old, to: plan)
        }
    }

    public func delete(_ id: UUID) async throws {
        try await exclusively {
            await self.updateHistory()
            var record = try self.record(id)
            record.isDeleting = true
            try self.persist(record)
            await self.finishDeleting(record)
            await self.shareRoom()
            try? self.store.save(self.book)
        }
    }

    private func finishDeleting(_ record: ReminderRecord) async {
        let ids = [record.current, record.unfinished].compactMap { $0?.requests.map(\.id) }.flatMap { $0 }
        await gateway.removePending(ids: ids)
        await gateway.removeDelivered(ids: ids)
        var next = book
        next.records.removeAll { $0.id == record.id }
        // If this write fails, the record stays marked and the next check removes it.
        if (try? store.save(next)) != nil { book = next }
    }

    // MARK: Transaction

    private func commit(_ target: SchedulePlan, replacing old: ReminderRecord?) async throws -> SchedulePlan {
        let now = clock(), id = target.reminder.id
        let previous = old?.current?.requests.filter { $0.isExpected(at: now) } ?? []
        var target = target
        // Never pass the system limit, even for a moment. Other reminders first give back what they were not promised.
        // When both sets still do not fit, the old IDs are used again.
        let others = await pendingOfOthers(id) + previous.count
        let missing = others + target.requests.count - SchedulePlanner.systemLimit
        if missing > 0, await takeBack(missing, except: id) < missing {
            for (index, request) in previous.enumerated() where index < target.requests.count { target.requests[index].id = request.id }
        }
        let kept = await alertsOfOthers(id)
        var record = old ?? ReminderRecord(id: id)
        record.unfinished = target
        record.lastError = nil
        try persist(record)

        guard await register(target.requests), await holds(target, now: clock()), await kept.isSubset(of: alertsOfOthers(id)) else {
            await restore(previous, removing: target.requests)
            record.unfinished = nil
            var error = EngineError.couldNotSchedule
            // Putting the old alerts back is checked as well, and tried a second time in full.
            if let plan = old?.current, plan.reminder.status(at: now) == .active, !(await holds(plan, now: clock())) {
                await repair(&record, plan, now: clock(), allowed: await gateway.isAllowed())
                if record.current?.coverage == .failed { error = .scheduleLost }
            }
            var next = book
            next.records.removeAll { $0.id == id && old == nil }
            if old != nil { next.put(record) }
            if (try? store.save(next)) != nil { book = next }
            throw error
        }
        await finish(&record, target)
        return target
    }

    /// Removes the old alerts and marks the new schedule confirmed.
    private func finish(_ record: inout ReminderRecord, _ target: SchedulePlan) async {
        let keep = Set(target.requests.map(\.id))
        let now = clock()
        let outdated = record.current?.requests.filter { !keep.contains($0.id) && !$0.isArriving(at: now) }.map(\.id) ?? []
        await gateway.removePending(ids: outdated)
        record.current = target
        record.unfinished = nil
        record.lastChecked = clock()
        record.lastError = nil
        let confirmed = record
        // Registration is already correct. If this write fails, the next check finishes it from the saved operation.
        if (try? persist(confirmed)) == nil { book.put(confirmed) }
    }

    private func register(_ requests: [ScheduledRequest]) async -> Bool {
        for request in requests {
            do { try await gateway.add(request) } catch { return false }
        }
        return true
    }

    private func restore(_ previous: [ScheduledRequest], removing added: [ScheduledRequest]) async {
        let old = Set(previous.map(\.id))
        await gateway.removePending(ids: added.map(\.id).filter { !old.contains($0) })
        let reused = Set(added.map(\.id)).intersection(old)
        _ = await register(previous.filter { reused.contains($0.id) })
    }

    private func replaceWithoutScheduling(_ old: ReminderRecord, _ plan: SchedulePlan) throws -> SchedulePlan {
        var record = old
        record.current = plan
        try persist(record)
        return plan
    }

    /// The person has seen the message. A schedule that is still missing keeps it.
    public func clearErrors() async {
        await exclusively {
            for index in self.book.records.indices where self.book.records[index].current?.coverage != .failed { self.book.records[index].lastError = nil }
            try? self.store.save(self.book)
        }
    }

    // MARK: Checking

    /// Compares every reminder with what iOS holds. Runs on launch, on return to the foreground and after permission changes.
    public func reconcile() async {
        await exclusively { if self.storage != .locked { await self.reconcileNow() } }
    }

    private func reconcileNow() async {
        let allowed = await gateway.isAllowed()
        for record in book.records where record.isDeleting { await finishDeleting(record) }
        await updateHistory()
        await removeSpent()
        // Read again each time: making room for one reminder can change the next.
        for id in book.records.map(\.id) {
            guard var record = book.records.first(where: { $0.id == id }) else { continue }
            let now = clock()
            if let target = record.unfinished {
                await settle(&record, target, now: now, allowed: allowed)
            } else if let plan = record.current {
                await repair(&record, plan, now: now, allowed: allowed)
            }
            record.lastChecked = now
            if record.current == nil { book.records.removeAll { $0.id == record.id } } else { book.put(record) }
        }
        if allowed { await shareRoom() }
        await removeStrays()
        // A failed write here loses nothing: the same check runs again next time.
        try? store.save(book)
    }

    /// A crash interrupted this change: finish it if iOS holds all of it, otherwise go back or schedule it again.
    private func settle(_ record: inout ReminderRecord, _ target: SchedulePlan, now: Date, allowed: Bool) async {
        if await holds(target, now: now) { return await finish(&record, target) }
        if let current = record.current, await holds(current, now: now) {
            await restore(current.requests, removing: target.requests)
            record.unfinished = nil
            record.lastError = "Your last change was interrupted, so the previous schedule was kept."
            return
        }
        let ids = target.requests + (record.current?.requests ?? [])
        await gateway.removePending(ids: ids.map(\.id))
        record.unfinished = nil
        await reschedule(&record, target.reminder, now: now, allowed: allowed)
    }

    private func repair(_ record: inout ReminderRecord, _ plan: SchedulePlan, now: Date, allowed: Bool) async {
        if plan.coverage == .notAllowed || plan.coverage == .failed {
            if allowed { await reschedule(&record, plan.reminder, now: now, allowed: true) }
            return
        }
        guard allowed, plan.reminder.status(at: now) == .active else { return }
        var plan = plan
        if !plan.countsWeeksAsPhone {
            await gateway.removePending(ids: plan.requests.map(\.id))
            return await reschedule(&record, plan.reminder, now: now, allowed: true)
        }
        if plan.reminder.quiet != nil, let old = plan.zone, old != SchedulePlanner.zone(at: now), plan.isLocal {
            let zone = SchedulePlanner.zone(at: now)
            if plan.isPacked || plan.requests.contains(where: { $0.followsClock == true }) {
                // These were set with a clock change in mind, so only a journey moves them. That kept them out of the down time
                // while Mnesa could not run. Now the reminder's own interval and end apply again.
                if Self.offset(old, at: now) != Self.offset(zone, at: now) {
                    await gateway.removePending(ids: plan.requests.map(\.id))
                    return await reschedule(&record, plan.reminder, now: now, allowed: true)
                }
            } else {
                // iOS already followed the phone's clock, so the reminder's own dates move along with it.
                plan.reminder.nextDue += Double(Self.offset(old) - Self.offset(zone))
            }
            plan.zone = zone
            record.current = plan
        } else if plan.reminder.quiet != nil, plan.zone != SchedulePlanner.zone(at: now) {
            await gateway.removePending(ids: plan.requests.map(\.id))
            return await reschedule(&record, plan.reminder, now: now, allowed: true)
        }
        guard plan.reminder.upcoming(at: now) != nil else { return }
        let held = await fingerprints()
        let missing = plan.requests.filter { $0.isExpected(at: now) && held[$0.id] != $0.fingerprint }
        guard !missing.isEmpty else { return }
        let losesPhase = missing.contains { if case .every = $0.trigger { true } else { false } }
        if !losesPhase, await makeRoom(for: missing, except: record.id), await register(missing), await holds(plan, now: now) { return }
        await gateway.removePending(ids: plan.requests.map(\.id))
        await reschedule(&record, plan.reminder, now: now, allowed: true)
    }

    private static func offset(_ zone: String) -> Int { Int(zone.split(separator: " ").last ?? "") ?? 0 }
    /// What the clock of that place shows at `date`, also when its clock changed since.
    private static func offset(_ zone: String, at date: Date) -> Int {
        TimeZone(identifier: String(zone.split(separator: " ").first ?? ""))?.secondsFromGMT(for: date) ?? offset(zone)
    }

    /// Other reminders give back what they were not promised, so iOS never holds too many. False when that is not enough.
    private func makeRoom(for requests: [ScheduledRequest], except id: UUID) async -> Bool {
        let new = Set(requests.map(\.id))
        let missing = await gateway.pending().filter { !new.contains($0.id) }.count + new.count - SchedulePlanner.systemLimit
        guard missing > 0 else { return true }
        return await takeBack(missing, except: id) >= missing
    }

    /// Schedules again with nobody there to ask: exact timing first, and any limit is stored so the app can show it.
    private func reschedule(_ record: inout ReminderRecord, _ reminder: Reminder, now: Date, allowed: Bool) async {
        var reminder = reminder
        reminder.revision += 1
        var plan = SchedulePlan(reminder: reminder, requests: [], coverage: reminder.upcoming(at: now) == nil ? .none : .notAllowed)
        if allowed {
            let used = await slotsUsed(except: reminder.id, now: now)
            switch planner.plan(reminder, now: now, slotsUsedByOthers: used) {
            case .ready(let ready): plan = ready
            case .needsChoice(let choice):
                // One that was agreed to needs no message.
                if reminder.acceptsLimit != true { record.lastError = "Mnesa had to set this reminder again. Open it to see how far its alerts are scheduled." }
                if let limited = choice.limited { plan = limited } else { record.lastError = EngineError.noRoom.message }
            }
            var registered = await makeRoom(for: plan.requests, except: reminder.id)
            if registered { registered = await register(plan.requests) }
            let isHeld = await holds(plan, now: now)
            if !registered || !isHeld {
                await gateway.removePending(ids: plan.requests.map(\.id))
                plan.requests = []
                plan.coverage = .failed
                record.lastError = EngineError.couldNotSchedule.message
            }
        }
        record.current = plan
    }

    // MARK: Sharing room

    /// Deals out the requests nobody needs to limited reminders, always to the one that runs out first.
    /// Half of the room becomes a promise. The other half is extra, and is given back when another reminder needs it.
    private func shareRoom() async {
        guard book.records.contains(where: { if case .limited = $0.current?.coverage { $0.unfinished == nil } else { false } }),
              await gateway.isAllowed() else { return }
        let now = clock()
        // With more room or later weeks in reach, one can be set in full after all, or at least further ahead.
        for record in book.records {
            guard let plan = record.current, case .limited(let through) = plan.coverage, plan.reminder.upcoming(at: now) != nil else { continue }
            var reminder = plan.reminder
            reminder.revision += 1
            let used = await slotsUsed(except: record.id, now: now)
            let needed = plan.needed(at: now).count
            switch planner.plan(reminder, now: now, slotsUsedByOthers: used, keeping: needed) {
            case .ready(let whole):
                // One with an end may take what it needs, as when it is saved. Promises to others are counted as used.
                if reminder.endsAt != nil || whole.requests.count <= max(SchedulePlanner.share(of: SchedulePlanner.usable - used), needed) { _ = try? await commit(whole, replacing: record) }
            case .needsChoice(let choice):
                // A day more is worth setting it again.
                if let further = choice.limited, further.isPacked, case .limited(let date) = further.coverage, date.timeIntervalSince(through) >= 86_400 {
                    _ = try? await commit(further, replacing: record)
                }
            }
        }

        struct Share { var index: Int; var dates: [Date]; var promised: Int; var held = 0 }
        var room = SchedulePlanner.usable - (await slotsUsed(except: nil, now: now)), shares: [Share] = []
        for (index, record) in book.records.enumerated() {
            guard let plan = record.current, !plan.isPacked, case .limited(let through) = plan.coverage, plan.reminder.upcoming(at: now) != nil else { continue }
            let needed = plan.needed(at: now).count
            room += needed
            let dates = plan.reminder.occurrences(after: now, limit: SchedulePlanner.usable)
            shares.append(Share(index: index, dates: dates, promised: dates.filter { $0 <= through }.count))
        }
        guard !shares.isEmpty else { return }
        /// Raises one count at a time for whichever reminder would fall silent first.
        func deal(_ count: WritableKeyPath<Share, Int>, upTo total: Int) {
            while shares.reduce(0, { $0 + $1[keyPath: count] }) < total {
                func end(_ share: Share) -> Date { share[keyPath: count] == 0 ? now : share.dates[share[keyPath: count] - 1] }
                guard let next = shares.indices.filter({ shares[$0][keyPath: count] < shares[$0].dates.count }).min(by: { end(shares[$0]) < end(shares[$1]) }) else { return }
                shares[next][keyPath: count] += 1
            }
        }
        deal(\.promised, upTo: SchedulePlanner.share(of: room))
        for index in shares.indices { shares[index].held = shares[index].promised }
        deal(\.held, upTo: room)

        var removed: [String] = [], added: [ScheduledRequest] = []
        for share in shares {
            var plan = book.records[share.index].current!
            let wanted = Set(share.dates.prefix(share.held))
            var number = (plan.requests.compactMap { Int($0.id.split(separator: ".").last ?? "") }.max() ?? -1) + 1
            var kept: [Date: ScheduledRequest] = [:]
            for request in plan.requests where request.isExpected(at: now) {
                if case .once(let date) = request.trigger, wanted.contains(date), kept[date] == nil { kept[date] = request } else { removed.append(request.id) }
            }
            plan.requests = plan.requests.filter { $0.isArriving(at: now) } + share.dates.prefix(share.held).map { date in
                if let request = kept[date] { return request }
                defer { number += 1 }
                let request = ScheduledRequest(id: "\(ScheduledRequest.prefix)\(plan.reminder.id.uuidString).\(plan.reminder.revision).\(number)",
                                               reminderID: plan.reminder.id, content: NotificationContent(plan.reminder), trigger: .once(date), followsClock: planner.followsClock(plan.reminder, .once(date)))
                added.append(request)
                return request
            }
            if share.promised > 0 {
                let isAll = plan.reminder.endsAt != nil && plan.reminder.remainingCount(at: now) == share.promised
                plan.coverage = isAll ? .complete : .limited(through: share.dates[share.promised - 1])
            }
            plan.zone = plan.reminder.quiet == nil ? nil : SchedulePlanner.zone(at: now)
            book.records[share.index].current = plan
        }
        guard !removed.isEmpty || !added.isEmpty else { return }
        // Saved first: after a crash the next check adds what is missing and removes what nobody owns.
        try? store.save(book)
        await gateway.removePending(ids: removed)
        _ = await register(added)

        // Only what iOS really kept is promised.
        let held = await fingerprints(), later = clock()
        for share in shares {
            var plan = book.records[share.index].current!
            let isKept = plan.requests.map { !$0.isExpected(at: later) || held[$0.id] == $0.fingerprint }
            guard let gap = isKept.firstIndex(of: false) else { continue }
            await gateway.removePending(ids: plan.requests[gap...].map(\.id))
            plan.requests = Array(plan.requests[..<gap])
            let last = plan.requests.last.flatMap { if case .once(let date) = $0.trigger { date } else { nil } } ?? later
            if case .limited(let through) = plan.coverage { plan.coverage = .limited(through: min(through, last)) } else { plan.coverage = .limited(through: last) }
            book.records[share.index].current = plan
        }
    }

    /// Removes up to `count` alerts that were never promised, the latest first. Returns how many.
    private func takeBack(_ count: Int, except id: UUID) async -> Int {
        let now = clock()
        let extras = book.records.filter { $0.id != id }.flatMap { record in (record.current?.requests ?? []).filter { record.current!.isExtra($0) && $0.isExpected(at: now) } }
        let given = Set(extras.sorted { $0.fireDate > $1.fireDate }.prefix(count).map(\.id))
        guard !given.isEmpty else { return 0 }
        var next = book
        for index in next.records.indices { next.records[index].current?.requests.removeAll { given.contains($0.id) } }
        guard (try? store.save(next)) != nil else { return 0 }
        book = next
        await gateway.removePending(ids: Array(given))
        return given.count
    }

    /// iOS can keep a request whose week is over. It would never fire again, but it takes room.
    private func removeSpent() async {
        let now = clock().addingTimeInterval(-60)
        let spent = Set(book.records.flatMap { ($0.current?.requests ?? []).filter { !$0.isExpected(at: now) }.map(\.id) })
        let left = await gateway.pending().map(\.id).filter(spent.contains)
        if !left.isEmpty { await gateway.removePending(ids: left) }
    }

    /// Alerts nobody owns are removed only when the reminder file was read in full.
    private func removeStrays() async {
        guard !book.mayMissReminders else { return }
        let owned = Set(book.records.flatMap { [$0.current, $0.unfinished].compactMap { $0?.requests.map(\.id) }.flatMap { $0 } })
        let strays = await gateway.pending().map(\.id).filter { $0.hasPrefix(ScheduledRequest.prefix) && !owned.contains($0) }
        if !strays.isEmpty { await gateway.removePending(ids: strays) }
    }

    /// Clears alerts left over from lost reminders. Only for when the person asks.
    public func removeUnknownAlerts() async {
        await exclusively {
            guard self.storage != .locked else { return }
            self.book.mayMissReminders = false
            await self.removeStrays()
            try? self.store.save(self.book)
        }
    }

    // MARK: History

    /// A tapped alert leaves Notification Center, but the tap itself proves that it arrived.
    public func confirm(_ alert: DeliveredAlert) async {
        await exclusively {
            self.tapped = self.tapped.suffix(HistoryLog.limit) + [alert]
            // Before the files are read there is nothing to match. The first check uses the list above.
            for case let plan? in self.book.records.map(\.current) where plan.requests.contains(where: { $0.id == alert.requestID }) {
                let slack = plan.reminder.deliverySlack
                guard let date = plan.reminder.latestOccurrence(after: alert.date.addingTimeInterval(-slack), through: alert.date.addingTimeInterval(slack)) else { continue }
                self.history.add(HistoryEvent(plan.reminder, date: date, state: .observed))
                try? self.historyStore.save(self.history)
            }
        }
    }

    private func updateHistory() async {
        // With notifications off, nothing was delivered.
        guard await gateway.isAllowed() else { return }
        let before = history, now = clock(), delivered = await gateway.delivered() + tapped
        for record in book.records {
            guard let plan = record.current, let last = record.lastChecked else { continue }
            if plan.reminder.quiet != nil, plan.zone != SchedulePlanner.zone(at: now), plan.isLocal {
                // Between a clock change and this check the dates cannot be told for sure, so only seen alerts count.
                let ids = Set(plan.requests.map(\.id))
                for alert in delivered where ids.contains(alert.requestID) && alert.date > last {
                    history.add(HistoryEvent(plan.reminder, date: alert.date.wholeSecond, state: .observed))
                }
            } else {
                history.addRegistered(plan, after: last, through: now, delivered: delivered)
            }
        }
        if history != before { try? historyStore.save(history) }
    }

    public func addToHistory(_ event: HistoryEvent) {
        history.add(event)
        try? historyStore.save(history)
    }

    public func clearHistory() async throws {
        try await exclusively {
            var empty = self.history
            empty.clear(at: self.clock())
            try self.historyStore.save(empty)
            self.history = empty
            // The store keeps the previous copy, which still has the old list.
            try? self.historyStore.save(empty)
        }
    }

    // MARK: Helpers

    private func record(_ id: UUID) throws -> ReminderRecord {
        guard let record = book.records.first(where: { $0.id == id && $0.current != nil && !$0.isDeleting }) else { throw EngineError.notFound }
        return record
    }

    private func persist(_ record: ReminderRecord) throws {
        var next = book
        next.put(record)
        do { try store.save(next) } catch { throw EngineError.couldNotSave }
        book = next
    }

    private func fingerprints() async -> [String: String] {
        Dictionary(await gateway.pending().map { ($0.id, $0.fingerprint) }) { first, _ in first }
    }

    private func holds(_ plan: SchedulePlan, now: Date) async -> Bool {
        let held = await fingerprints()
        return plan.requests.allSatisfy { !$0.isExpected(at: now) || held[$0.id] == $0.fingerprint }
    }

    /// Other reminders' alerts that iOS holds and that are not about to fire.
    private func alertsOfOthers(_ id: UUID) async -> Set<String> {
        let held = await fingerprints(), soon = clock().addingTimeInterval(10)
        return Set(book.records.filter { $0.id != id }.flatMap { $0.current?.requests ?? [] }
            .filter { held[$0.id] != nil && $0.isExpected(at: soon) }.map(\.id))
    }

    /// What other reminders cannot do without, and anything else iOS holds that is not theirs to give back.
    private func slotsUsed(except id: UUID?, now: Date) async -> Int {
        let others = book.records.filter { $0.id != id }
        let needed = others.reduce(0) { $0 + ($1.current?.needed(at: now).count ?? 0) }
        let extras = Set(others.flatMap { record in (record.current?.requests ?? []).filter { record.current!.isExtra($0) }.map(\.id) })
        let held = await gateway.pending().filter { !own(id).contains($0.id) && !extras.contains($0.id) }.count
        return max(held, needed)
    }

    /// Everything iOS holds that does not belong to this reminder.
    private func pendingOfOthers(_ id: UUID) async -> Int {
        await gateway.pending().filter { !own(id).contains($0.id) }.count
    }

    private func own(_ id: UUID?) -> Set<String> {
        Set(book.records.filter { $0.id == id }.flatMap { [$0.current, $0.unfinished].compactMap { $0?.requests.map(\.id) }.flatMap { $0 } })
    }

    /// An actor can start a second call while the first waits for iOS. This makes them take turns.
    private func exclusively<T>(_ work: () async throws -> T) async rethrows -> T {
        if isBusy { await withCheckedContinuation { waiters.append($0) } } else { isBusy = true }
        defer { if waiters.isEmpty { isBusy = false } else { waiters.removeFirst().resume() } }
        return try await work()
    }
}

extension ReminderBook {
    mutating func put(_ record: ReminderRecord) {
        if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = record } else { records.append(record) }
    }

    /// Two records with one ID would share alerts. The first is kept.
    var withoutDuplicates: ReminderBook {
        var seen = Set<UUID>(), result = self
        result.records = records.filter { seen.insert($0.id).inserted }
        return result
    }
}
