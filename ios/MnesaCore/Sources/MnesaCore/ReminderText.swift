import Foundation

/// All wording that depends on a date or a reminder. English, matching the approved design.
public struct ReminderText: Sendable {
    public var uses24Hour: Bool
    public var calendar: Calendar

    public init(uses24Hour: Bool, calendar: Calendar = .current) {
        self.uses24Hour = uses24Hour
        self.calendar = calendar
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    public func time(_ date: Date) -> String { format(date, uses24Hour ? "HH:mm" : "h:mm a") }

    /// "9:55 AM", "Tomorrow · 9:55 AM" or "Dec 27 · 9:55 AM".
    public func when(_ date: Date, now: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return time(date) }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow · " + time(date)
        }
        return format(date, "MMM d") + " · " + time(date)
    }

    public static func every(_ span: Span) -> String {
        let unit = span.unit.rawValue
        return "Every " + (span.count == 1 ? String(unit.dropLast()) : "\(span.count) \(unit)")
    }

    /// "00:14:30", or "3d 00h 00m" from one day up.
    public static func countdown(to due: Date, now: Date) -> String {
        let total = max(0, Int(due.timeIntervalSince(now).rounded(.up)))
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        let hours = total / 3600, minutes = total % 3600 / 60
        if total >= 86_400 { return "\(total / 86_400)d \(pad(hours % 24))h \(pad(minutes))m" }
        return "\(pad(hours)):\(pad(minutes)):\(pad(total % 60))"
    }

    /// The trailing text on a card.
    public func cardNext(_ reminder: Reminder, now: Date) -> String {
        switch reminder.status(at: now) {
        case .active: reminder.upcoming(at: now).map { when($0, now: now) } ?? "Finishing"
        case .paused: "Paused"
        case .ended: "Restart"
        }
    }

    public func cardEnd(_ reminder: Reminder, now: Date) -> String {
        guard let end = reminder.endsAt else { return "No end" }
        return reminder.status(at: now) == .ended ? "Ended" : "Until " + when(end, now: now)
    }

    public static func alertHint(_ style: AlertStyle) -> String {
        switch style {
        case .banner: "A brief notification that disappears automatically."
        case .alert: "Stays visible until dismissed while Mnesa is open. Otherwise your iPhone settings decide."
        case .silent: "Quiet delivery to your notification history."
        }
    }

    /// The line under the duration control.
    public func scheduleHint(_ draft: ReminderDraft, editing old: Reminder?, now: Date) -> String {
        guard draft.changesTiming(of: old, now: now) else { return "Your existing schedule will be preserved." }
        guard let interval = draft.interval?.validSeconds else { return "Choose a repeat interval." }
        guard interval >= ReminderDraft.shortestInterval else { return "The shortest interval is 1 minute." }
        var length: Int?
        if draft.hasDuration {
            guard let seconds = draft.duration?.validSeconds, seconds >= interval else {
                return "Duration must allow at least one reminder."
            }
            length = seconds
        }
        let start = now.wholeSecond
        let status = old?.status(at: now)
        var date = start.addingTimeInterval(Double(interval)), total = (length ?? 0) / interval
        if draft.hasQuiet {
            var named = draft
            named.title = "-"
            do {
                var reminder = try named.reminder(editing: old, now: now)
                reminder.isPaused = false
                date = reminder.upcoming(at: now) ?? date
                if length != nil { total = reminder.remainingCount(at: now) ?? total }
            } catch { return "Check the down time below." }
        }
        var first = "First alert at \(when(date, now: now))."
        if status == .paused { first = "Stays paused. The first alert comes one interval after you resume." }
        if status == .ended { first = "Saving restarts this reminder. " + first }
        guard let length else { return first + (status == .paused ? "" : " Repeats until you pause or delete it.") }
        return first + " Ends \(when(start.addingTimeInterval(Double(length)), now: now)). \(total) total alert\(total == 1 ? "" : "s")."
    }

    /// The line under the down time control.
    public func quietHint(_ draft: ReminderDraft, editing old: Reminder?, now: Date) -> String {
        guard draft.hasQuiet else { return "Alerts can arrive at any time of day." }
        var named = draft
        named.title = "-"
        do { _ = try named.reminder(editing: old, now: now) } catch let problem as ReminderDraft.Problem {
            if [.emptyQuiet, .alwaysQuiet].contains(problem) { return problem.message }
        } catch {}
        return "No alerts from \(time(minute: draft.quiet.start)) to \(time(minute: draft.quiet.end)), every day." + (draft.hasDuration ? " The duration keeps running." : "")
    }

    private func time(minute: Int) -> String {
        time(calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date(timeIntervalSince1970: 1_798_102_800)) ?? Date())
    }

    /// The promised last alert, and the later one that holds while no other reminder needs the room.
    public func reach(_ date: Date, _ further: Date?, now: Date) -> String {
        when(date, now: now) + (further.map { ", or \(when($0, now: now)) if no other reminder needs the room" } ?? "")
    }

    public func coverage(through date: Date, reach further: Date? = nil, now: Date) -> String {
        "Scheduled through \(reach(date, further, now: now)). Open Mnesa or tap Okay on an alert before then to continue."
    }
}

public enum ReminderFilter: String, CaseIterable, Sendable {
    case all, active, paused, ended
    public var title: String { rawValue.capitalized }

    public func includes(_ reminder: Reminder, now: Date) -> Bool {
        self == .all || reminder.status(at: now).rawValue == rawValue
    }
    public var emptyTitle: String { self == .all ? "A little peace of mind." : "No \(rawValue) reminders" }
    public var emptyMessage: String { self == .all ? "Create your first reminder below." : "Your reminders will appear here." }
}

public enum ReminderSort: String, Codable, CaseIterable, Sendable {
    case nextUp, name, newest

    public var title: String {
        switch self {
        case .nextUp: "Next up"
        case .name: "Name"
        case .newest: "Newest"
        }
    }
    public var next: ReminderSort {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

extension Sequence where Element == Reminder {
    public func sorted(by sort: ReminderSort, now: Date) -> [Reminder] {
        // The offset keeps equal reminders in a steady order.
        enumerated().sorted { a, b in
            switch sort {
            case .nextUp:
                let x = a.element.upcoming(at: now) ?? .distantFuture, y = b.element.upcoming(at: now) ?? .distantFuture
                if x != y { return x < y }
            case .name:
                let order = a.element.title.caseInsensitiveCompare(b.element.title)
                if order != .orderedSame { return order == .orderedAscending }
            case .newest:
                if a.element.createdAt != b.element.createdAt { return a.element.createdAt > b.element.createdAt }
            }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// The hero's reminder: the earliest alert, whatever the filter or sort.
    public func nextUp(now: Date) -> (reminder: Reminder, due: Date)? {
        sorted(by: .nextUp, now: now).first.flatMap { r in r.upcoming(at: now).map { (r, $0) } }
    }
}
