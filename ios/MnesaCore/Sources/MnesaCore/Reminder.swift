import Foundation

public enum TimeUnit: String, Codable, CaseIterable, Sendable {
    case seconds, minutes, hours, days, weeks

    public var seconds: Int {
        switch self {
        case .seconds: 1
        case .minutes: 60
        case .hours: 3600
        case .days: 86_400
        case .weeks: 604_800
        }
    }
    /// "Minutes", as shown in the unit menus.
    public var title: String { rawValue.capitalized }
}

/// A whole number of units. Days are always 24 elapsed hours.
public struct Span: Codable, Equatable, Hashable, Sendable {
    /// The prototype's guard: ten 365-day years.
    public static let maximumSeconds = 315_360_000

    public var count: Int
    public var unit: TimeUnit

    public init(_ count: Int, _ unit: TimeUnit) {
        self.count = count
        self.unit = unit
    }

    /// Nil when the span is not positive, overflows or is longer than ten years.
    public var validSeconds: Int? {
        let (value, overflow) = count.multipliedReportingOverflow(by: unit.seconds)
        return count > 0 && !overflow && value <= Self.maximumSeconds ? value : nil
    }
}

public enum AlertStyle: String, Codable, CaseIterable, Sendable {
    case banner, alert, silent

    public var title: String { rawValue.capitalized }

    /// The separate settings behind each visible choice, so more can be added without touching scheduling.
    public var delivery: AlertDelivery {
        switch self {
        case .banner: AlertDelivery(showsInApp: true, waitsForDismissal: false, sound: .standard, interruption: .active)
        case .alert: AlertDelivery(showsInApp: true, waitsForDismissal: true, sound: .standard, interruption: .active)
        case .silent: AlertDelivery(showsInApp: false, waitsForDismissal: false, sound: .none, interruption: .passive)
        }
    }
}

public struct AlertDelivery: Codable, Equatable, Sendable {
    public enum Sound: String, Codable, Sendable { case none, standard }
    public enum Interruption: String, Codable, Sendable { case passive, active }

    public var showsInApp: Bool
    public var waitsForDismissal: Bool
    public var sound: Sound
    public var interruption: Interruption
}

/// The six paired icons and colors.
public enum ReminderIcon: String, Codable, CaseIterable, Sendable {
    case water, move, eye, book, heart, bell
}

public enum ReminderStatus: String, CaseIterable, Sendable {
    case active, paused, ended
    public var title: String { rawValue.capitalized }
}

public struct Reminder: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var createdAt: Date
    public var title: String
    public var message: String
    public var icon: ReminderIcon
    public var alert: AlertStyle
    public var interval: Span
    public var duration: Span?
    /// Nil when every alert is delivered.
    public var quiet: QuietHours?
    /// When the current schedule started.
    public var activatedAt: Date
    /// The fixed end. An alert due exactly then is included.
    public var endsAt: Date?
    /// One due date of the schedule. Every later one is a whole number of intervals after it.
    public var nextDue: Date
    public var isPaused: Bool
    /// Seconds left until the next alert, frozen while paused.
    public var pausedRemaining: Int?
    /// The person agreed that Mnesa has to add alerts now and then. Forgotten when the timing changes.
    public var acceptsLimit: Bool?
    /// Increases with every change, so results for an older schedule can be ignored.
    public var revision: Int

    public var intervalSeconds: Int { interval.validSeconds ?? Span.maximumSeconds }
}

extension Date {
    /// Schedules use whole seconds. Rounding down keeps a clock pattern's first match one full interval away.
    public var wholeSecond: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}

// MARK: - Dates

extension Reminder {
    public func status(at now: Date) -> ReminderStatus {
        if let endsAt, now >= endsAt { return .ended }
        return isPaused ? .paused : .active
    }

    /// The first due date after `now`, ignoring the end. Missed periods are skipped, never queued.
    public func due(after now: Date) -> Date {
        guard nextDue <= now else { return nextDue }
        let step = Double(intervalSeconds)
        let passed = (now.timeIntervalSince(nextDue) / step).rounded(.down) + 1
        return nextDue.addingTimeInterval(passed * step)
    }

    /// The next alert that will really happen, or nil when paused, ended or finishing.
    public func upcoming(at now: Date) -> Date? {
        guard status(at: now) == .active else { return nil }
        guard let due = allowed(from: due(after: now)) else { return nil }
        if let endsAt, due > endsAt { return nil }
        return due
    }

    /// Up to `limit` alerts after `now`, including one exactly at the end.
    public func occurrences(after now: Date, limit: Int) -> [Date] {
        guard limit > 0, let first = upcoming(at: now) else { return [] }
        guard quiet != nil else {
            return (0..<min(limit, remainingCount(from: first))).map { first.addingTimeInterval(Double($0 * intervalSeconds)) }
        }
        var dates = [first]
        while dates.count < limit, let next = allowed(from: dates.last!.addingTimeInterval(Double(intervalSeconds))), next <= endsAt ?? .distantFuture {
            dates.append(next)
        }
        return dates
    }

    /// Alerts left in a finite schedule. Nil when there is no end.
    public func remainingCount(at now: Date) -> Int? {
        guard endsAt != nil else { return nil }
        guard let first = upcoming(at: now) else { return 0 }
        return remainingCount(from: first)
    }

    private func remainingCount(from first: Date) -> Int {
        guard let endsAt else { return .max }
        guard let quiet else { return Int(endsAt.timeIntervalSince(first)) / intervalSeconds + 1 }
        // Counts one stretch between two quiet periods at a time.
        var count = 0, next: Date? = first
        while let date = next, date <= endsAt {
            let stop = min(endsAt, quiet.nextStart(after: date).addingTimeInterval(-1))
            let inStretch = max(0, Int(stop.timeIntervalSince(date))) / intervalSeconds + 1
            count += inStretch
            next = allowed(from: date.addingTimeInterval(Double(inStretch * intervalSeconds)))
        }
        return count
    }

    /// How far a delivery may be from its due date and still belong to it.
    var deliverySlack: TimeInterval { min(5, Double(intervalSeconds) / 2) }

    /// The latest alert at or before `now`, if the schedule had one after `earlier`.
    public func latestOccurrence(after earlier: Date, through now: Date) -> Date? {
        let first = due(after: earlier)
        let limit = min(now, endsAt ?? now)
        guard !isPaused, first <= limit else { return nil }
        let steps = (limit.timeIntervalSince(first) / Double(intervalSeconds)).rounded(.down)
        return allowed(before: first.addingTimeInterval(steps * Double(intervalSeconds)), after: earlier)
    }
}
