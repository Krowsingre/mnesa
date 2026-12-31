import MnesaCore
import Observation
import SwiftUI

enum Sheet: Equatable {
    case editor(UUID?)
    case delete(UUID)
    case settings
    case history
    case clearHistory
    case choice(ReminderChange, ScheduleChoice)
    case notice(title: String, message: String)
}

/// The only thing that changes every second. Only the countdown reads it.
@MainActor @Observable
final class Ticker {
    var now: Date
    init(now: Date) { self.now = now }
}

@MainActor @Observable
final class AppModel {
    var reminders: [Reminder] = []
    var coverage: [UUID: Coverage] = [:]
    /// Alerts set beyond what is promised, while no other reminder needs the room.
    var reach: [UUID: Date] = [:]
    var history: [HistoryEvent] = []
    var notificationsAllowed = false

    var filter = ReminderFilter.all
    var sort: ReminderSort { didSet { defaults.set(sort.rawValue, forKey: "sort") } }
    var uses24Hour: Bool { didSet { defaults.set(uses24Hour, forKey: "uses24Hour") } }
    var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }

    var sheet: Sheet?
    var draft = ReminderDraft()
    var editorError: String?
    var alerts = InAppAlertQueue()

    /// The date the list was last drawn for. It moves only when something on screen changes.
    private(set) var listDate: Date
    let ticker: Ticker

    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored private let engine: ReminderEngine
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var nextListChange = Date.distantPast
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private var shownSnapshot = 0
    @ObservationIgnored private var hasStarted = false

    static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "Mnesa", directoryHint: .isDirectory)
    }

    init(engine: ReminderEngine, defaults: UserDefaults = .standard, clock: @escaping () -> Date = { Date() }) {
        self.engine = engine
        self.defaults = defaults
        self.clock = clock
        sort = defaults.string(forKey: "sort").flatMap(ReminderSort.init) ?? .nextUp
        uses24Hour = defaults.bool(forKey: "uses24Hour")
        appearance = defaults.string(forKey: "appearance").flatMap(Appearance.init) ?? .system
        listDate = clock()
        ticker = Ticker(now: clock())
    }

    // MARK: Showing

    var text: ReminderText { ReminderText(uses24Hour: uses24Hour) }
    var visible: [Reminder] { reminders.filter { filter.includes($0, now: listDate) }.sorted(by: sort, now: listDate) }
    var nextUp: (reminder: Reminder, due: Date)? { reminders.nextUp(now: listDate) }
    func reminder(_ id: UUID?) -> Reminder? { reminders.first { $0.id == id } }

    func start() async {
        await engine.start()
        hasStarted = true
        await refresh()
        switch await engine.storage {
        case .ready: break
        case .recovered: sheet = .notice(title: "Reminders restored", message: "Your saved reminders were damaged, so Mnesa opened the previous copy. Check that your latest changes are there.")
        case .damaged: sheet = .notice(title: "Reminders could not be opened", message: "The saved file is damaged. Mnesa kept a copy of it and did not remove any scheduled alerts.")
        case .locked: sheet = .notice(title: "Mnesa could not open your reminders", message: EngineError.storageLocked.message)
        }
    }

    func sceneChanged(isActive: Bool) {
        ticking?.cancel()
        ticking = nil
        guard isActive else { return }
        // Dates are worked out again from now, so nothing that was missed is replayed.
        ticker.now = clock()
        ticking = Task { [weak self] in
            while !Task.isCancelled, let self {
                self.tick()
                // Due dates are whole seconds, so the countdown changes exactly on them.
                let part = self.clock().timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
                try? await Task.sleep(for: .seconds(1.005 - part))
            }
        }
        check()
    }

    /// Compares the schedule with what iOS holds, and lists what arrived meanwhile.
    func check() {
        guard hasStarted else { return }
        Task {
            if await engine.storage == .locked { await start() } else { await engine.reconcile(); await refresh() }
        }
    }

    /// An alert was tapped, cleared or answered with one of its buttons, perhaps while Mnesa was closed.
    func respond(_ action: SystemNotifications.Action?, to id: UUID?) async {
        // Reads the files first when iOS has just started Mnesa, and adds alerts.
        await refreshInBackground()
        guard let id, reminder(id) != nil else { return }
        switch action {
        case .pause: await carryOut(.pause(id), .ask)
        case .stop: await carryOut(.stop(id), .ask)
        case .okay, nil: break
        }
    }

    func refreshInBackground() async {
        // Reading the files includes the same check.
        if hasStarted { await engine.reconcile() } else { await engine.start() }
        await refresh()
    }

    /// When it is useful to run in the background. Nil when iOS can do the rest alone.
    var nextRefresh: Date? {
        let now = clock()
        let dates = reminders.compactMap { reminder -> Date? in
            guard reminder.status(at: now) == .active else { return nil }
            switch coverage[reminder.id] {
            case .limited(let through): return now.addingTimeInterval(through.timeIntervalSince(now) / 2)
            // Notices a new time zone or a clock change.
            default: return reminder.quiet == nil ? nil : now.addingTimeInterval(12 * 3600)
            }
        }
        return dates.min().map { max($0, now.addingTimeInterval(15 * 60)) }
    }

    private func refresh() async {
        let snapshot = await engine.snapshot()
        // Two can be on their way at once. The older one must not replace the newer.
        guard snapshot.number > shownSnapshot else { return }
        shownSnapshot = snapshot.number
        let records = snapshot.records
        history = snapshot.history
        reminders = records.compactMap { $0.current?.reminder }
        coverage = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0.current?.coverage ?? .none) })
        reach = Dictionary(uniqueKeysWithValues: records.compactMap { record in record.current?.reach.map { (record.id, $0) } })
        notificationsAllowed = snapshot.isAllowed
        updateList()
        // Something went wrong with nobody watching. It is said once, unless it is still wrong.
        if sheet == nil, let record = records.first(where: { $0.lastError != nil }), let message = record.lastError {
            sheet = .notice(title: "Check “\(record.current?.reminder.title ?? "")”", message: message)
            await engine.clearErrors()
        }
    }

    func updateList() {
        listDate = clock()
        ticker.now = listDate
        let midnight = Calendar.current.nextDate(after: listDate, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
        nextListChange = reminders.flatMap { [$0.upcoming(at: listDate), $0.endsAt.flatMap { $0 > listDate ? $0 : nil }] }
            .compactMap { $0 }.min().map { min($0, midnight ?? $0) } ?? midnight ?? .distantFuture
    }

    private func tick() {
        let last = ticker.now, now = clock()
        ticker.now = now
        guard now >= nextListChange || now < listDate else { return }
        for (reminder, date) in reminders.due(since: last, now: now) {
            let event = HistoryEvent(reminder, date: date, state: .presented)
            Task { await engine.addToHistory(event); history = await engine.history.events }
            if reminder.alert.delivery.showsInApp { alerts.add(InAppAlert(reminder)) }
            Task {
                await engine.repeatIfPossible(reminder.id)
                await refresh()
                // Adds alerts in place of this one, once iOS has delivered it.
                try? await Task.sleep(for: .seconds(6))
                await engine.reconcile()
                await refresh()
            }
        }
        updateList()
    }

    // MARK: Actions

    func openEditor(_ id: UUID? = nil) {
        draft = reminder(id).map(ReminderDraft.init) ?? ReminderDraft()
        editorError = nil
        sheet = .editor(id)
    }

    func save() {
        guard case .editor(let id) = sheet else { return }
        perform(.save(draft, editing: id))
    }

    /// Taps are never dropped: the engine takes them one at a time.
    func toggle(_ id: UUID) { Task { await carryOut(.toggle(id), .ask) } }

    func perform(_ change: ReminderChange, resolution: ScheduleResolution = .ask) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            await carryOut(change, resolution)
            isWorking = false
        }
    }

    private func carryOut(_ change: ReminderChange, _ resolution: ScheduleResolution) async {
        do {
            switch try await engine.perform(change, resolution: resolution) {
            case .needsChoice(let choice):
                sheet = .choice(change, choice)
            case .done:
                await refresh()
                switch change {
                case .save:
                    filter = .all
                    sheet = nil
                case .toggle(let id):
                    if reminder(id)?.status(at: listDate) == .paused { alerts.remove(reminder: id) }
                    if case .choice = sheet { sheet = nil }
                case .pause(let id), .stop(let id): alerts.remove(reminder: id)
                }
            }
        } catch {
            let message = (error as? EngineError)?.message ?? error.localizedDescription
            if case .editor = sheet { editorError = message } else { sheet = .notice(title: "Reminder not changed", message: message) }
        }
    }

    func cancelChoice(_ change: ReminderChange) {
        // The draft is still there, so a save returns to it.
        if case .save(_, let id) = change { sheet = .editor(id) } else { sheet = nil }
    }

    /// Opens the reminder that did not fit, also after its switch was used.
    func adjust(_ change: ReminderChange) {
        if case .toggle(let id) = change { openEditor(id) } else { cancelChoice(change) }
    }

    func clearHistory() {
        Task {
            do {
                try await engine.clearHistory()
                history = await engine.history.events
                if sheet == .clearHistory { sheet = .history }
            } catch {
                sheet = .notice(title: "History not cleared", message: "Your iPhone could not save the change. Try again.")
            }
        }
    }

    func delete(_ id: UUID) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await engine.delete(id)
                alerts.remove(reminder: id)
                await refresh()
                sheet = nil
            } catch {
                sheet = .notice(title: "Reminder not deleted", message: (error as? EngineError)?.message ?? error.localizedDescription)
            }
        }
    }

    func preview() {
        let alert = InAppAlert(previewing: draft)
        alerts.add(alert)
        let event = HistoryEvent(reminderID: nil, title: alert.title, message: alert.message, alert: alert.style, date: clock(), state: .preview)
        Task { await engine.addToHistory(event); history = await engine.history.events }
    }

    func showAll() {
        filter = .all
        sheet = nil
    }
}
