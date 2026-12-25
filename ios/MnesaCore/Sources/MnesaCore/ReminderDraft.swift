import Foundation

/// What the editor holds. Nothing here is saved until `reminder(editing:now:)` succeeds.
public struct ReminderDraft: Equatable, Sendable {
    public static let titleLimit = 70
    public static let messageLimit = 300
    /// Below a minute iOS cannot repeat one request, and delivery is less dependable.
    public static let shortestInterval = 60
    /// Minute alerts are set for one block of this length at a time.
    public static let longestMinuteBlock = 3600

    public var title = ""
    public var message = ""
    public var icon = ReminderIcon.bell
    public var alert = AlertStyle.banner
    /// Nil while the field holds something that is not a whole number.
    public var intervalCount: Int? = 1
    public var intervalUnit = TimeUnit.hours
    public var hasDuration = false
    public var durationCount: Int? = 8
    public var durationUnit = TimeUnit.hours
    public var hasQuiet = false
    public var quiet = QuietHours(start: 23 * 60, end: 7 * 60)

    /// Lets tests build reminders the way version 0.2 did, with minute alerts of any length. Never set by the app.
    public var allowsOldTiming = false

    public init() {}

    public init(_ reminder: Reminder) {
        title = reminder.title
        message = reminder.message
        icon = reminder.icon
        alert = reminder.alert
        intervalCount = reminder.interval.count
        intervalUnit = reminder.interval.unit
        if let duration = reminder.duration {
            hasDuration = true
            durationCount = duration.count
            durationUnit = duration.unit
        }
        if let hours = reminder.quiet {
            hasQuiet = true
            quiet = hours
        }
    }

    public enum Problem: Error, Equatable, Sendable {
        case missingTitle, invalidInterval, invalidDuration, emptyQuiet, alwaysQuiet, quietInterval, minuteInterval, minuteBlock

        public var message: String {
            switch self {
            case .missingTitle: "Enter a reminder title."
            case .invalidInterval: "Choose a whole-number interval from 1 minute up to 10 years."
            case .invalidDuration: "Choose a duration at least as long as the interval, up to 10 years."
            case .emptyQuiet: "Choose two different times for the down time."
            case .alwaysQuiet: "Every alert would fall in the down time."
            case .quietInterval: "With down time, choose an interval of 1, 2, 3, 4, 6, 8, 12 or 24 hours."
            case .minuteInterval: "Choose 1 to 60 minutes, or use whole hours."
            case .minuteBlock: "Minute alerts run for up to 1 hour at a time."
            }
        }
    }

    public var interval: Span? { intervalCount.map { Span($0, intervalUnit) } }
    public var duration: Span? { hasDuration ? durationCount.map { Span($0, durationUnit) } : nil }

    /// Anything but whole hours.
    public var usesMinutes: Bool { interval?.validSeconds.map { $0 % 3600 != 0 } ?? (intervalUnit == .minutes) }

    /// Switching to minutes fills in the one hour they may run, unless a shorter duration is already set.
    public mutating func setIntervalUnit(_ unit: TimeUnit) {
        intervalUnit = unit
        guard usesMinutes, !hasDuration || (duration?.validSeconds ?? .max) > Self.longestMinuteBlock else { return }
        hasDuration = true
        durationCount = 1
        durationUnit = .hours
    }

    /// Rules for new timing. Reminders from an earlier version keep running, and their text can still be edited.
    func checkTiming() throws {
        guard !allowsOldTiming || (interval?.validSeconds ?? 0) < Self.shortestInterval, let seconds = interval?.validSeconds else { return }
        if seconds < Self.shortestInterval { throw Problem.invalidInterval }
        guard usesMinutes else { return }
        if seconds > 3600 { throw Problem.minuteInterval }
        guard let length = duration?.validSeconds, length <= Self.longestMinuteBlock else { throw Problem.minuteBlock }
    }

    /// Whether saving would restart the timing. Equal lengths in other units (60 minutes, 1 hour) do not.
    public func changesTiming(of reminder: Reminder?, now: Date) -> Bool {
        guard let reminder, reminder.status(at: now) != .ended else { return true }
        return interval?.validSeconds != reminder.interval.validSeconds
            || hasDuration != (reminder.duration != nil)
            || duration?.validSeconds != reminder.duration?.validSeconds
    }

    public func validate() throws {
        if title.trimmed.isEmpty { throw Problem.missingTitle }
        guard let seconds = interval?.validSeconds else { throw Problem.invalidInterval }
        if hasDuration {
            guard let length = duration?.validSeconds, length >= seconds else { throw Problem.invalidDuration }
        }
        if hasQuiet {
            // Each time of day needs its own daily request. Whole hours that divide a day need few enough to always fit.
            guard seconds % 3600 == 0, 86_400 % seconds == 0 else { throw Problem.quietInterval }
            if quiet.start == quiet.end { throw Problem.emptyQuiet }
        }
    }

    /// The reminder to save. Pass `restart` to begin a new interval even when only the content changed.
    public func reminder(editing old: Reminder?, now: Date, id: UUID = UUID(), restart: Bool = false) throws -> Reminder {
        try validate()
        if changesTiming(of: old, now: now) { try checkTiming() }
        let start = now.wholeSecond
        let interval = interval!, seconds = interval.validSeconds!
        var result = old ?? Reminder(
            id: id, createdAt: now, title: "", message: "", icon: icon, alert: alert, interval: interval, duration: duration, quiet: nil,
            activatedAt: start, endsAt: nil, nextDue: start, isPaused: false, pausedRemaining: nil, revision: 0)
        let wasPaused = old?.status(at: now) == .paused
        let newTiming = changesTiming(of: old, now: now)
        result.title = String(title.trimmed.prefix(Self.titleLimit))
        result.message = String(message.trimmed.prefix(Self.messageLimit))
        result.icon = icon
        result.alert = alert
        result.interval = interval
        result.duration = duration
        result.quiet = hasQuiet ? quiet : nil
        result.revision += 1
        if newTiming {
            result.activatedAt = start
            result.nextDue = start.addingTimeInterval(Double(seconds))
            result.endsAt = duration.map { start.addingTimeInterval(Double($0.validSeconds!)) }
            result.isPaused = wasPaused
            result.pausedRemaining = wasPaused ? seconds : nil
        } else if restart {
            result.restartInterval(now: now)
        }
        if result.quiet != nil, newTiming || result.quiet != old?.quiet {
            var running = result
            running.isPaused = false
            // A daily alert can stay inside the down time for months, until the clocks change.
            guard let next = running.upcoming(at: now), next.timeIntervalSince(running.due(after: now)) < 14 * 86_400 else { throw Problem.alwaysQuiet }
        }
        return result
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Switch

extension Reminder {
    /// Freezes the time left. A fixed end keeps approaching.
    public func paused(now: Date) -> Reminder {
        var result = self
        result.pausedRemaining = max(1, Int(due(after: now).timeIntervalSince(now.wholeSecond)))
        result.isPaused = true
        result.revision += 1
        return result
    }

    /// Continues with the frozen time.
    public func resumed(now: Date) -> Reminder {
        var result = self
        result.nextDue = now.wholeSecond.addingTimeInterval(Double(max(1, pausedRemaining ?? intervalSeconds)))
        result.isPaused = false
        result.pausedRemaining = nil
        result.revision += 1
        return result
    }

    /// Runs an ended reminder again for its full length.
    public func restarted(now: Date) -> Reminder {
        var result = self
        let start = now.wholeSecond
        result.activatedAt = start
        result.nextDue = start.addingTimeInterval(Double(intervalSeconds))
        result.endsAt = duration?.validSeconds.map { start.addingTimeInterval(Double($0)) }
        result.isPaused = false
        result.pausedRemaining = nil
        result.revision += 1
        return result
    }

    /// What the card's switch does in the current state.
    public func toggled(now: Date) -> Reminder {
        switch status(at: now) {
        case .active: paused(now: now)
        case .paused: resumed(now: now)
        case .ended: restarted(now: now)
        }
    }

    /// Starts a new interval now and leaves the end alone. Used only when the person chose it.
    public mutating func restartInterval(now: Date) {
        activatedAt = now.wholeSecond
        nextDue = activatedAt.addingTimeInterval(Double(intervalSeconds))
        if isPaused { pausedRemaining = intervalSeconds }
    }
}
