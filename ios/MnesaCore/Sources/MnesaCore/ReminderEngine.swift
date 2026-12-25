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
    case noRoom
    case storageLocked

    public var message: String {
        switch self {
        case .invalid(let problem): problem.message
        case .notFound: "This reminder no longer exists."
        case .couldNotSave: "Mnesa could not save this change. Nothing was changed."
        case .couldNotSchedule: "Your iPhone did not accept this schedule. Nothing was changed."
        case .noRoom: "There is no room for this schedule. Wait until your minute alerts end, or pause a reminder first."
        case .storageLocked: "Unlock your iPhone, then open Mnesa again."
        }
    }
}

public enum StorageState: Equatable, Sendable { case ready, recovered, damaged, locked }

/// Owns every reminder. Changes run one at a time: saved first, then registered, checked and confirmed.
public actor ReminderEngine {
    private let store: FileStore<ReminderBook>
    private let historyStore: FileStore<HistoryLog>
    private let gateway: any NotificationGateway
    private let planner: SchedulePlanner
    private let clock: @Sendable () -> Date

    private var book = ReminderBook()
    public private(set) var history = HistoryLog()
    public private(set) var storage = StorageState.locked

    /// Alerts the person opened, which Notification Center no longer lists.
    private var tapped: [DeliveredAlert] = []
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(directory: URL, files: any FileAccess = DiskFiles(), gateway: any NotificationGateway,
                planner: SchedulePlanner = SchedulePlanner(), clock: @escaping @Sendable () -> Date = { Date() }) {
        store = FileStore(url: directory.appendingPathComponent("reminders.json"), version: 1, files: files)
        historyStore = FileStore(url: directory.appendingPathComponent("history.json"), version: 1, files: files)
        self.gateway = gateway
        self.planner = planner
        self.clock = clock
    }

    /// Confirmed reminders, oldest first.
    public var records: [ReminderRecord] { book.records.filter { $0.current != nil && !$0.isDeleting } }

    public var isAllowed: Bool { get async { await gateway.isAllowed() } }

    // MARK: Loading

    /// Reads the files and settles anything a crash left unfinished.
    public func start() async {
        await exclusively {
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
            if self.storage != .locked { await self.reconcileNow() }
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
            if let plan = old?.current, plan.coverage != .notAllowed, plan.reminder.quiet == reminder.quiet, plan.requests.first?.content ?? NotificationContent(reminder) == NotificationContent(reminder),
               !draft.changesTiming(of: plan.reminder, now: now) {
                return .done(try replaceWithoutScheduling(old!, SchedulePlan(reminder: reminder, requests: plan.requests, coverage: plan.coverage, zone: plan.zone)))
            }
        case .toggle(let id):
            old = try record(id)
            reminder = old!.current!.reminder.toggled(now: now)
        }
        if resolution == .restartInterval { reminder.restartInterval(now: now) }

        guard reminder.upcoming(at: now) != nil, await gateway.isAllowed() else {
            let coverage: Coverage = reminder.upcoming(at: now) == nil ? .none : .notAllowed
            return .done(try await commit(SchedulePlan(reminder: reminder, requests: [], coverage: coverage), replacing: old))
        }
        let used = await slotsUsed(except: reminder.id, now: now)
        switch planner.plan(reminder, now: now, slotsUsedByOthers: used) {
        case .ready(let plan):
            return .done(try await commit(plan, replacing: old))
        case .needsChoice(let choice):
            guard choice.limited != nil || choice.restart != nil else { throw EngineError.noRoom }
            guard resolution == .limitedCoverage, let plan = choice.limited else { return .needsChoice(choice) }
            return .done(try await commit(plan, replacing: old))
        }
    }

    /// Right when an alert is due, a limited reminder can go back to one repeating request without moving.
    public func repeatIfPossible(_ id: UUID) async {
        await exclusively {
            let now = self.clock()
            guard self.storage != .locked, let old = try? self.record(id), var reminder = old.current?.reminder,
                  case .limited = old.current?.coverage, await self.gateway.isAllowed() else { return }
            reminder.revision += 1
            guard case .ready(let plan) = self.planner.plan(reminder, now: now, slotsUsedByOthers: await self.slotsUsed(except: id, now: now)) else { return }
            // If this fails, the limited schedule is still there.
            _ = try? await self.commit(plan, replacing: old)
        }
    }

    public func delete(_ id: UUID) async throws {
        try await exclusively {
            await self.updateHistory()
            var record = try self.record(id)
            record.isDeleting = true
            try self.persist(record)
            await self.finishDeleting(record)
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
        // Never pass the system limit, even for a moment: reuse the old IDs when both sets do not fit.
        if await slotsUsed(except: id, now: now) + previous.count + target.requests.count > SchedulePlanner.systemLimit {
            for (index, request) in previous.enumerated() where index < target.requests.count { target.requests[index].id = request.id }
        }
        let others = await alertsOfOthers(id)
        var record = old ?? ReminderRecord(id: id)
        record.unfinished = target
        record.lastError = nil
        try persist(record)

        guard await register(target.requests), await holds(target, now: clock()), await others.isSubset(of: alertsOfOthers(id)) else {
            await restore(previous, removing: target.requests)
            record.unfinished = nil
            record.lastError = EngineError.couldNotSchedule.message
            var next = book
            next.records.removeAll { $0.id == id && old == nil }
            if old != nil { next.put(record) }
            if (try? store.save(next)) != nil { book = next }
            throw EngineError.couldNotSchedule
        }
        await finish(&record, target)
        return target
    }

    /// Removes the old alerts and marks the new schedule confirmed.
    private func finish(_ record: inout ReminderRecord, _ target: SchedulePlan) async {
        let keep = Set(target.requests.map(\.id))
        let outdated = record.current?.requests.map(\.id).filter { !keep.contains($0) } ?? []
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

    // MARK: Checking

    /// Compares every reminder with what iOS holds. Runs on launch, on return to the foreground and after permission changes.
    public func reconcile() async {
        await exclusively { if self.storage != .locked { await self.reconcileNow() } }
    }

    private func reconcileNow() async {
        let allowed = await gateway.isAllowed()
        for record in book.records where record.isDeleting { await finishDeleting(record) }
        await updateHistory()
        for var record in book.records {
            let now = clock()
            if let target = record.unfinished {
                await settle(&record, target, now: now, allowed: allowed)
            } else if let plan = record.current {
                await repair(&record, plan, now: now, allowed: allowed)
            }
            record.lastChecked = now
            if record.current == nil { book.records.removeAll { $0.id == record.id } } else { book.put(record) }
        }
        if allowed { await extendLimited() }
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
        if plan.coverage == .notAllowed {
            if allowed { await reschedule(&record, plan.reminder, now: now, allowed: true) }
            return
        }
        if plan.coverage == .untilStopped, plan.reminder.upcoming(at: now) == nil {
            await gateway.removePending(ids: plan.requests.map(\.id))
            record.current = SchedulePlan(reminder: plan.reminder, requests: [], coverage: .none)
            return
        }
        guard allowed, plan.reminder.status(at: now) == .active else { return }
        if plan.reminder.quiet != nil, plan.zone != SchedulePlanner.zone(at: now) {
            await gateway.removePending(ids: plan.requests.map(\.id))
            return await reschedule(&record, plan.reminder, now: now, allowed: true)
        }
        guard plan.reminder.upcoming(at: now) != nil else { return }
        let held = await fingerprints()
        let missing = plan.requests.filter { $0.isExpected(at: now) && held[$0.id] != $0.fingerprint }
        guard !missing.isEmpty else { return }
        let losesPhase = missing.contains { if case .every = $0.trigger { true } else { false } }
        if !losesPhase, await register(missing), await holds(plan, now: now) { return }
        await gateway.removePending(ids: plan.requests.map(\.id))
        await reschedule(&record, plan.reminder, now: now, allowed: true)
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
                record.lastError = "Part of this schedule had to be set again."
                if let limited = choice.limited { plan = limited } else { record.lastError = EngineError.noRoom.message }
            }
            let registered = await register(plan.requests)
            let isHeld = await holds(plan, now: now)
            if !registered || !isHeld {
                await gateway.removePending(ids: plan.requests.map(\.id))
                plan.requests = []
                plan.coverage = .notAllowed
                record.lastError = EngineError.couldNotSchedule.message
            }
        }
        record.current = plan
    }

    /// Hands free slots to reminders with limited coverage, always to the one that runs out first.
    private func extendLimited() async {
        let now = clock()
        // With fewer alerts left or more free slots, the whole schedule can fit after all.
        for record in book.records {
            guard let plan = record.current else { continue }
            switch plan.coverage {
            case .limited, .untilStopped: break
            default: continue
            }
            var reminder = plan.reminder
            reminder.revision += 1
            if case .ready(let whole) = planner.plan(reminder, now: now, slotsUsedByOthers: await slotsUsed(except: record.id, now: now)),
               whole.coverage != plan.coverage {
                _ = try? await commit(whole, replacing: record)
            }
        }
        var free = planner.budget - planner.reserve - (await slotsUsed(except: nil, now: now))
        var added: [UUID: [ScheduledRequest]] = [:]
        while free > 0 {
            let candidates = book.records.compactMap { record -> (Int, Date)? in
                guard let plan = record.current, case .limited(let through) = plan.coverage,
                      let index = book.records.firstIndex(where: { $0.id == record.id }) else { return nil }
                return (index, through)
            }
            guard let (index, through) = candidates.min(by: { $0.1 < $1.1 }), var plan = book.records[index].current,
                  let next = plan.reminder.occurrences(after: max(through, now), limit: 1).first else { break }
            let number = (plan.requests.compactMap { Int($0.id.split(separator: ".").last ?? "") }.max() ?? -1) + 1
            let request = ScheduledRequest(id: "\(ScheduledRequest.prefix)\(plan.reminder.id.uuidString).\(plan.reminder.revision).\(number)",
                                           reminderID: plan.reminder.id, content: NotificationContent(plan.reminder), trigger: .once(next))
            guard await register([request]) else { break }
            plan.zone = plan.reminder.quiet == nil ? nil : SchedulePlanner.zone(at: now)
            plan.requests = plan.requests.filter { $0.isExpected(at: now) } + [request]
            plan.coverage = plan.reminder.occurrences(after: next, limit: 1).isEmpty ? .complete : .limited(through: next)
            book.records[index].current = plan
            added[plan.reminder.id, default: []].append(request)
            free -= 1
        }
        // Coverage is promised only for what iOS really kept.
        let held = await fingerprints()
        for (id, requests) in added where requests.contains(where: { held[$0.id] == nil }) {
            guard let index = book.records.firstIndex(where: { $0.id == id }), var plan = book.records[index].current else { continue }
            plan.requests.removeAll { held[$0.id] == nil && $0.isExpected(at: now) }
            let dates = plan.requests.compactMap { if case .once(let date) = $0.trigger { date } else { nil } }
            plan.coverage = .limited(through: dates.max() ?? now)
            book.records[index].current = plan
        }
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
            history.addRegistered(plan, after: last, through: now, delivered: delivered)
        }
        if history != before { try? historyStore.save(history) }
    }

    public func addToHistory(_ event: HistoryEvent) {
        history.add(event)
        try? historyStore.save(history)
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

    /// The larger of what is promised and what iOS holds, so forgotten alerts count as well.
    private func slotsUsed(except id: UUID?, now: Date) async -> Int {
        let own = Set(book.records.filter { $0.id == id }.flatMap { [$0.current, $0.unfinished].compactMap { $0?.requests.map(\.id) }.flatMap { $0 } })
        let held = await gateway.pending().filter { !own.contains($0.id) }.count
        let promised = book.records.filter { $0.id != id }.reduce(0) { $0 + ($1.current?.requests.filter { $0.isExpected(at: now) }.count ?? 0) }
        return max(held, promised)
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
