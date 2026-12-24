import Foundation

/// The part of a reminder that iOS shows. Icon changes, and Banner to Alert, leave it the same.
public struct NotificationContent: Codable, Equatable, Sendable {
    public var title: String
    public var body: String
    public var sound: AlertDelivery.Sound
    public var interruption: AlertDelivery.Interruption

    public init(_ reminder: Reminder) {
        title = reminder.title
        body = reminder.message.isEmpty ? "Time for your reminder." : reminder.message
        sound = reminder.alert.delivery.sound
        interruption = reminder.alert.delivery.interruption
    }
}

/// Clock fields in GMT. Leaving out the larger fields makes the match repeat.
public struct ClockMatch: Codable, Equatable, Hashable, Sendable {
    public var weekday: Int?
    public var hour: Int?
    public var minute: Int?
    public var second: Int

    public var components: DateComponents {
        var result = DateComponents()
        result.calendar = Self.gmt
        result.timeZone = Self.gmt.timeZone
        result.weekday = weekday
        result.hour = hour
        result.minute = minute
        result.second = second
        return result
    }
    static let gmt: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
}

public enum RequestTrigger: Codable, Equatable, Sendable {
    /// Repeats this many seconds after registration, and again after each delivery.
    case every(seconds: Int)
    case clock(ClockMatch)
    case once(Date)
}

public struct ScheduledRequest: Codable, Equatable, Identifiable, Sendable {
    public static let prefix = "mnesa."
    public var id: String
    public var reminderID: UUID
    public var content: NotificationContent
    public var trigger: RequestTrigger

    /// One-shot alerts leave the pending list when they fire, so a missing one is only a fault before its date.
    public func isExpected(at now: Date) -> Bool {
        if case .once(let date) = trigger { return date > now }
        return true
    }
}

public enum Coverage: Codable, Equatable, Sendable {
    /// Nothing is scheduled: paused, ended or finishing.
    case none
    /// Continues with no end, without opening Mnesa.
    case endless
    /// Every alert up to the reminder's own end.
    case complete
    /// Ends early unless Mnesa is opened before this date.
    case limited(through: Date)
    /// Notifications are not allowed, so alerts appear only while Mnesa is open.
    case notAllowed
}

public struct SchedulePlan: Codable, Equatable, Sendable {
    public var reminder: Reminder
    public var requests: [ScheduledRequest]
    public var coverage: Coverage
}

public struct ScheduleChoice: Equatable, Sendable {
    /// Restarts the interval now and keeps going. Nil when that would not help.
    public var restart: SchedulePlan?
    /// Keeps the exact next time for as long as the free slots allow. Nil when there are none.
    public var limited: SchedulePlan?
}

public enum PlanResult: Equatable, Sendable {
    case ready(SchedulePlan)
    case needsChoice(ScheduleChoice)
}

public struct SchedulePlanner: Sendable {
    /// iOS keeps 64 pending requests and silently drops the earliest registered beyond that.
    public static let systemLimit = 64

    /// The most requests Mnesa plans for. The rest is room for replacing a schedule safely.
    public var budget: Int
    /// The most slots one clock pattern may use.
    public var patternLimit: Int
    /// Slots that open-ended coverage leaves free, so one limited reminder cannot block every new one.
    public var reserve: Int

    public init(budget: Int = 60, patternLimit: Int = 12, reserve: Int = 12) {
        self.budget = min(budget, Self.systemLimit)
        self.patternLimit = patternLimit
        self.reserve = reserve
    }

    /// Slots a clock pattern needs, or nil when the interval does not divide a minute, hour, day or week.
    public static func patternCost(seconds: Int) -> Int? {
        patternPeriod(seconds: seconds).map { $0 / seconds }
    }
    private static func patternPeriod(seconds: Int) -> Int? {
        [60, 3600, 86_400, 604_800].first { $0 % seconds == 0 }
    }

    /// Picks the cheapest way to deliver exactly what was asked in the slots other reminders are not using.
    public func plan(_ reminder: Reminder, now: Date, slotsUsedByOthers: Int) -> PlanResult {
        guard let next = reminder.upcoming(at: now) else {
            return .ready(SchedulePlan(reminder: reminder, requests: [], coverage: .none))
        }
        let free = max(0, budget - slotsUsedByOthers)
        if let total = reminder.remainingCount(at: now) {
            if total <= free { return .ready(oneShots(reminder, now: now, count: total, coverage: .complete)) }
            return .needsChoice(ScheduleChoice(restart: nil, limited: limited(reminder, now: now, free: free)))
        }
        if let plan = endless(reminder, next: next, now: now, free: free) { return .ready(plan) }
        // A fresh interval may fit where the exact next time does not.
        var restarted = reminder
        restarted.restartInterval(now: now)
        return .needsChoice(ScheduleChoice(
            restart: restarted.nextDue == next ? nil : endless(restarted, next: restarted.nextDue, now: now, free: free),
            limited: limited(reminder, now: now, free: free)))
    }

    private func endless(_ reminder: Reminder, next: Date, now: Date, free: Int) -> SchedulePlan? {
        let seconds = reminder.intervalSeconds
        var triggers: [RequestTrigger]?
        if seconds >= 60, next == now.wholeSecond.addingTimeInterval(Double(seconds)) {
            triggers = [.every(seconds: seconds)]
        }
        // Checked by cost before anything is expanded: a 7-minute pattern would need 1,440 slots.
        if let period = Self.patternPeriod(seconds: seconds), period / seconds <= patternLimit, period / seconds < triggers?.count ?? .max {
            triggers = (0..<(period / seconds)).map { slot in
                let date = next.addingTimeInterval(Double(slot * seconds))
                let c = ClockMatch.gmt.dateComponents([.weekday, .hour, .minute, .second], from: date)
                return .clock(ClockMatch(
                    weekday: period == 604_800 ? c.weekday : nil, hour: period >= 86_400 ? c.hour : nil,
                    minute: period >= 3600 ? c.minute : nil, second: c.second!))
            }
        }
        guard let triggers, triggers.count <= free else { return nil }
        return SchedulePlan(reminder: reminder, requests: requests(reminder, triggers), coverage: .endless)
    }

    /// Individual alerts for as far as the free slots reach.
    public func limited(_ reminder: Reminder, now: Date, free: Int) -> SchedulePlan? {
        let dates = reminder.occurrences(after: now, limit: max(free - reserve, min(free, reserve)))
        guard let last = dates.last else { return nil }
        let complete = reminder.remainingCount(at: now) == dates.count
        return oneShots(reminder, now: now, count: dates.count, coverage: complete ? .complete : .limited(through: last))
    }

    private func oneShots(_ reminder: Reminder, now: Date, count: Int, coverage: Coverage) -> SchedulePlan {
        let triggers = reminder.occurrences(after: now, limit: count).map(RequestTrigger.once)
        return SchedulePlan(reminder: reminder, requests: requests(reminder, triggers), coverage: coverage)
    }

    private func requests(_ reminder: Reminder, _ triggers: [RequestTrigger]) -> [ScheduledRequest] {
        let content = NotificationContent(reminder)
        return triggers.enumerated().map { index, trigger in
            ScheduledRequest(id: "\(ScheduledRequest.prefix)\(reminder.id.uuidString).\(reminder.revision).\(index)",
                             reminderID: reminder.id, content: content, trigger: trigger)
        }
    }
}
