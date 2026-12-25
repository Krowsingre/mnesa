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

/// Clock fields in GMT, or on the phone's own clock. Leaving out the larger fields makes the match repeat.
public struct ClockMatch: Codable, Equatable, Hashable, Sendable {
    public var weekday: Int?
    public var hour: Int?
    public var minute: Int?
    public var second: Int
    /// Follows the phone's clock through clock changes and time zones, so it can never enter the down time.
    public var isLocal: Bool?

    public var components: DateComponents {
        var result = DateComponents()
        if isLocal != true {
            result.calendar = Self.gmt
            result.timeZone = Self.gmt.timeZone
        }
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
    /// A one-shot alert of a reminder with down time. It keeps its time on the phone's clock on a journey, so it cannot arrive in the down time.
    public var followsClock: Bool?

    /// The reminder a request belongs to, from its ID alone.
    public static func reminderID(in id: String) -> UUID? {
        id.hasPrefix(prefix) ? id.dropFirst(prefix.count).split(separator: ".").first.flatMap { UUID(uuidString: String($0)) } : nil
    }

    /// Only for one-shot alerts.
    var fireDate: Date { if case .once(let date) = trigger { date } else { .distantPast } }

    /// iOS may be delivering it at this moment, so it must not be removed.
    func isArriving(at now: Date) -> Bool { fireDate <= now && fireDate > now.addingTimeInterval(-5) }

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
    /// Too many alerts to set at once. Every alert up to this date is promised, and Mnesa adds more whenever it runs.
    /// Later requests are extra: they are given back when another reminder needs the room.
    case limited(through: Date)
    /// Notifications are not allowed, so alerts appear only while Mnesa is open.
    case notAllowed
    /// iOS did not accept the schedule. Every check tries again.
    case failed
}

public struct SchedulePlan: Codable, Equatable, Sendable {
    public var reminder: Reminder
    public var requests: [ScheduledRequest]
    public var coverage: Coverage
    /// The phone's time zone and its distance from GMT when the down time was worked out. Nil without down time.
    public var zone: String?

    /// The requests this reminder cannot do without. The rest of a limited one can be given back.
    func needed(at now: Date) -> [ScheduledRequest] {
        requests.filter { $0.isExpected(at: now) && !isExtra($0) }
    }
    func isExtra(_ request: ScheduledRequest) -> Bool {
        if case .limited(let through) = coverage, case .once(let date) = request.trigger { return date > through }
        return false
    }
    /// Every request follows the phone's clock.
    var isLocal: Bool {
        !requests.isEmpty && requests.allSatisfy { if case .clock(let match) = $0.trigger { match.isLocal == true } else { $0.followsClock == true } }
    }
}

public struct ScheduleChoice: Equatable, Sendable {
    /// Restarts the interval now and keeps going. Nil when that would not help.
    public var restart: SchedulePlan?
    /// Keeps the exact times and needs Mnesa to add alerts now and then. Nil when there is no room at all.
    public var limited: SchedulePlan?
}

public enum PlanResult: Equatable, Sendable {
    case ready(SchedulePlan)
    case needsChoice(ScheduleChoice)
}

public struct SchedulePlanner: Sendable {
    /// iOS keeps 64 pending requests and silently drops the earliest registered beyond that.
    public static let systemLimit = 64

    /// One stays free, so a reminder with one request can be replaced before the old request goes.
    public static let usable = systemLimit - 1

    public init() {}

    /// Slots a clock pattern needs, or nil when the interval does not divide a minute, hour, day or week.
    public static func patternCost(seconds: Int) -> Int? {
        patternPeriod(seconds: seconds).map { $0 / seconds }
    }
    private static func patternPeriod(seconds: Int) -> Int? {
        [60, 3600, 86_400, 604_800].first { $0 % seconds == 0 }
    }

    /// Picks the cheapest way to deliver exactly what was asked in the slots other reminders do not need.
    /// `keeping` is how many alerts a limited reminder was already promised.
    public func plan(_ reminder: Reminder, now: Date, slotsUsedByOthers: Int, keeping: Int = 0) -> PlanResult {
        guard let next = reminder.upcoming(at: now) else {
            return .ready(SchedulePlan(reminder: reminder, requests: [], coverage: .none))
        }
        let free = max(0, Self.usable - slotsUsedByOthers)
        if let total = reminder.remainingCount(at: now) {
            // One request for each alert ends by itself.
            if total <= free { return .ready(oneShots(reminder, now: now, count: total, coverage: .complete)) }
        } else if let plan = endless(reminder, next: next, now: now, free: free) {
            return .ready(plan)
        }
        // A fresh interval may fit where the exact next time does not. With an end or down time it changes nothing.
        var restart: SchedulePlan?
        if reminder.endsAt == nil, reminder.quiet == nil {
            var restarted = reminder
            restarted.restartInterval(now: now)
            if restarted.nextDue != next { restart = endless(restarted, next: restarted.nextDue, now: now, free: free) }
        }
        let limited = limited(reminder, now: now, count: min(free, max(Self.share(of: free), keeping)))
        return .needsChoice(ScheduleChoice(restart: restart, limited: limited))
    }

    /// Limited reminders are promised half of the room. They use the rest as well until another reminder needs it.
    static func share(of free: Int) -> Int { (free + 1) / 2 }

    /// The phone's zone now, for noticing a clock change or a journey later.
    static func zone(at now: Date) -> String {
        let zone = QuietHours.phoneZone()
        return "\(zone.identifier) \(zone.secondsFromGMT(for: now))"
    }

    private func endless(_ reminder: Reminder, next: Date, now: Date, free: Int) -> SchedulePlan? {
        let seconds = reminder.intervalSeconds
        if reminder.quiet != nil { return endlessWithQuietHours(reminder, next: next, now: now, free: free) }
        var triggers: [RequestTrigger]?
        if seconds >= 60, next == now.wholeSecond.addingTimeInterval(Double(seconds)) {
            triggers = [.every(seconds: seconds)]
        }
        // Checked by cost before anything is expanded: a 7-minute pattern would need 1,440 requests.
        if let period = Self.patternPeriod(seconds: seconds), period / seconds <= free, period / seconds < triggers?.count ?? .max {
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

    /// One daily request for every alert outside the down time, on the phone's own clock.
    private func endlessWithQuietHours(_ reminder: Reminder, next: Date, now: Date, free: Int) -> SchedulePlan? {
        let seconds = reminder.intervalSeconds, isWeekly = seconds == 604_800
        guard let quiet = reminder.quiet, isWeekly || 86_400 % seconds == 0 else { return nil }
        // The clock as it is now, so that a clock change on the first day cannot skip or double a time.
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = TimeZone(secondsFromGMT: QuietHours.phoneZone().secondsFromGMT(for: now))!
        let first = reminder.due(after: now)
        var triggers: [RequestTrigger] = []
        for slot in 0..<(isWeekly ? 1 : 86_400 / seconds) {
            let c = clock.dateComponents([.weekday, .hour, .minute, .second], from: first.addingTimeInterval(Double(slot * seconds)))
            if quiet.contains(minute: c.hour! * 60 + c.minute!) { continue }
            triggers.append(.clock(ClockMatch(weekday: isWeekly ? c.weekday : nil, hour: c.hour, minute: c.minute, second: c.second!, isLocal: true)))
            if triggers.count > free { return nil }
        }
        guard !triggers.isEmpty else { return nil }
        return SchedulePlan(reminder: reminder, requests: requests(reminder, triggers), coverage: .endless, zone: Self.zone(at: now))
    }

    /// The next alerts one by one, without promising the rest.
    public func limited(_ reminder: Reminder, now: Date, count: Int) -> SchedulePlan? {
        let dates = reminder.occurrences(after: now, limit: count)
        guard let last = dates.last else { return nil }
        let complete = reminder.remainingCount(at: now) == dates.count
        return oneShots(reminder, now: now, count: dates.count, coverage: complete ? .complete : .limited(through: last))
    }

    private func oneShots(_ reminder: Reminder, now: Date, count: Int, coverage: Coverage) -> SchedulePlan {
        let triggers = reminder.occurrences(after: now, limit: count).map(RequestTrigger.once)
        return SchedulePlan(reminder: reminder, requests: requests(reminder, triggers), coverage: coverage,
                            zone: reminder.quiet == nil ? nil : Self.zone(at: now))
    }

    func followsClock(_ reminder: Reminder, _ trigger: RequestTrigger) -> Bool? {
        if case .once = trigger, reminder.quiet != nil { true } else { nil }
    }

    private func requests(_ reminder: Reminder, _ triggers: [RequestTrigger]) -> [ScheduledRequest] {
        let content = NotificationContent(reminder)
        return triggers.enumerated().map { index, trigger in
            ScheduledRequest(id: "\(ScheduledRequest.prefix)\(reminder.id.uuidString).\(reminder.revision).\(index)",
                             reminderID: reminder.id, content: content, trigger: trigger,
                             followsClock: followsClock(reminder, trigger))
        }
    }
}
