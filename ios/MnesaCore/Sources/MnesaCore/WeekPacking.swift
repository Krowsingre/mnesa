import Foundation

/// One week of one year. A repeating request that names it fires at its clock times inside that week and never again,
/// so it ends by itself. iOS cannot do that with a year and a month, which match only once.
public struct WeekMatch: Codable, Equatable, Hashable, Sendable {
    public var year: Int
    public var number: Int
    /// How weeks are counted: the weekday they start on, from 1 for Sunday, and how many days of a year its first week needs.
    public var firstWeekday: Int
    public var minimumDays: Int
    /// The distance from GMT in seconds of the place whose midnight ends the week, or the name of its time zone.
    /// Without either the week follows the phone's clock.
    public var offset: Int?
    public var place: String?
    /// The last alert.
    public var last: Date

    /// A calendar in which this week has this number.
    static func calendar(firstWeekday: Int, minimumDays: Int, zone: TimeZone) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = zone
        result.firstWeekday = firstWeekday
        result.minimumDaysInFirstWeek = minimumDays
        return result
    }

    /// How the phone's region counts weeks. iOS has to use that for a request that follows the phone's clock, because one that
    /// brings its own calendar stays in the time zone it was made in. Nil when the phone does not use the Gregorian calendar.
    /// Only tests replace this.
    nonisolated(unsafe) static var phoneWeek: () -> (firstWeekday: Int, minimumDays: Int)? = {
        let calendar = Calendar.current
        return calendar.identifier == .gregorian ? (calendar.firstWeekday, calendar.minimumDaysInFirstWeek) : nil
    }
    /// Where the week belongs. Nil when it follows the phone.
    var zone: TimeZone? { offset.flatMap { TimeZone(secondsFromGMT: $0) } ?? place.flatMap { TimeZone(identifier: $0) } }
    /// The phone still counts weeks this way.
    var isCurrent: Bool { offset != nil || place != nil || Self.phoneWeek().map { $0 == (firstWeekday, minimumDays) } ?? false }
}

/// Covers a long list of alerts with requests that repeat inside a single week. Nothing is added to or left out of the list.
extension SchedulePlanner {
    private static let week = 604_800.0

    /// Requests for every alert through `end`, or nil when more than `budget` are needed.
    func packed(_ reminder: Reminder, now: Date, through end: Date, budget: Int, onlyFollowing: Bool = false) -> [RequestTrigger]? {
        if reminder.quiet == nil { return packedAroundTheClock(reminder, now: now, through: end, budget: budget) }
        let zone = QuietHours.phoneZone()
        if let rules = WeekMatch.phoneWeek(), let following = packedWithQuietHours(
            reminder, now: now, through: end, budget: budget, WeekMatch.calendar(firstWeekday: rules.firstWeekday, minimumDays: rules.minimumDays, zone: zone), place: nil) { return following }
        if onlyFollowing { return nil }
        // The region's weeks do not suit every end. Weeks of our own do, but iOS keeps those in this time zone, so after a journey
        // they stay on the clock of home until Mnesa runs again. Any weekday can start them; the best one leaves the fewest single alerts.
        return (1...7).compactMap {
            packedWithQuietHours(reminder, now: now, through: end, budget: budget, WeekMatch.calendar(firstWeekday: $0, minimumDays: 1, zone: zone), place: zone.identifier)
        }.min { $0.count < $1.count }
    }

    /// Without down time any midnight will do, so the weeks are counted back from just after the last alert.
    private func packedAroundTheClock(_ reminder: Reminder, now: Date, through end: Date, budget: Int) -> [RequestTrigger]? {
        let step = reminder.intervalSeconds
        guard step >= 60, let first = reminder.upcoming(at: now), first <= end, first.timeIntervalSince(now) <= Double(step),
              let period = [60, 3600, 86_400].first(where: { $0 % step == 0 }) else { return nil }
        let last = first.addingTimeInterval((end.timeIntervalSince(first) / Double(step)).rounded(.down) * Double(step))
        // The first full minute after the last alert, and the place where it is midnight then.
        let boundary = Date(timeIntervalSince1970: (last.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
        let weeks = Int((boundary.timeIntervalSince(now) / Self.week).rounded(.up)), slots = period / step
        guard weeks * slots <= budget else { return nil }
        var offset = (86_400 - Int(boundary.timeIntervalSince1970) % 86_400) % 86_400
        if offset > 43_200 { offset -= 86_400 }
        let zone = TimeZone(secondsFromGMT: offset)!
        let calendar = WeekMatch.calendar(firstWeekday: WeekMatch.calendar(firstWeekday: 1, minimumDays: 1, zone: zone).component(.weekday, from: boundary), minimumDays: 1, zone: zone)

        var triggers: [RequestTrigger] = []
        for back in 0..<weeks {
            let close = boundary.addingTimeInterval(-Double(back) * Self.week)
            let name = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: close.addingTimeInterval(-1))
            // The last alerts of the week, one for each request.
            let final = first.addingTimeInterval((close.addingTimeInterval(-1).timeIntervalSince(first) / Double(step)).rounded(.down) * Double(step))
            for slot in 0..<slots {
                let date = final.addingTimeInterval(-Double(slot * step))
                guard date >= first else { continue }
                let c = calendar.dateComponents([.hour, .minute, .second], from: date)
                triggers.append(.clock(ClockMatch(
                    hour: period >= 86_400 ? c.hour : nil, minute: period >= 3600 ? c.minute : nil, second: c.second!,
                    week: WeekMatch(year: name.yearForWeekOfYear!, number: name.weekOfYear!, firstWeekday: calendar.firstWeekday, minimumDays: 1, offset: offset, last: date))))
            }
        }
        return triggers
    }

    /// With down time the weeks are the phone's own. A time of day that does not happen on every day left of a week gets single alerts.
    private func packedWithQuietHours(_ reminder: Reminder, now: Date, through end: Date, budget: Int, _ calendar: Calendar, place: String?) -> [RequestTrigger]? {
        // A request covers at most seven alerts here.
        guard 86_400 % reminder.intervalSeconds == 0 else { return nil }
        let dates = Array(reminder.occurrences(after: now, limit: budget * 7 + 1).prefix { $0 <= end })
        guard !dates.isEmpty, dates.count <= budget * 7 else { return nil }
        var groups: [DateComponents: [Date]] = [:], order: [DateComponents] = []
        for date in dates {
            let key = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear, .hour, .minute, .second], from: date)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(date)
        }
        var triggers: [RequestTrigger] = []
        for key in order where triggers.count <= budget {
            let group = groups[key]!
            if group.count > 1, Self.fires(key, calendar, after: now) == group {
                triggers.append(.clock(ClockMatch(hour: key.hour, minute: key.minute, second: key.second!, isLocal: place == nil ? true : nil, week: WeekMatch(
                    year: key.yearForWeekOfYear!, number: key.weekOfYear!, firstWeekday: calendar.firstWeekday, minimumDays: calendar.minimumDaysInFirstWeek, place: place, last: group.last!))))
            } else {
                triggers += group.map(RequestTrigger.once)
            }
        }
        return triggers.count <= budget ? triggers : nil
    }

    /// The dates a week's request for one time of day still fires on. Empty when a clock change makes them uncertain.
    private static func fires(_ key: DateComponents, _ calendar: Calendar, after now: Date) -> [Date] {
        var day = DateComponents()
        day.yearForWeekOfYear = key.yearForWeekOfYear
        day.weekOfYear = key.weekOfYear
        var dates: [Date] = []
        for index in 0..<7 {
            day.weekday = (calendar.firstWeekday - 1 + index) % 7 + 1
            // Noon exists once on every day.
            day.hour = 12
            guard let noon = calendar.date(from: day) else { return [] }
            var parts = calendar.dateComponents([.year, .month, .day], from: noon)
            (parts.hour, parts.minute, parts.second) = (key.hour, key.minute, key.second)
            guard let date = calendar.date(from: parts) else { return [] }
            let real = calendar.dateComponents([.hour, .minute, .second], from: date)
            // Skipped by a clock change, or there twice.
            guard real.hour == key.hour, real.minute == key.minute else { return [] }
            for shift in [-3600.0, 3600] where calendar.component(.hour, from: date.addingTimeInterval(shift)) == key.hour { return [] }
            if date > now { dates.append(date) }
        }
        return dates
    }

    /// As far ahead as `budget` allows, for a reminder that cannot be set in full.
    func packedStart(_ reminder: Reminder, now: Date, budget: Int) -> (triggers: [RequestTrigger], through: Date)? {
        let calendar = WeekMatch.calendar(firstWeekday: 1, minimumDays: 1, zone: QuietHours.phoneZone()), today = calendar.startOfDay(for: now)
        // With down time every day adds something. Without it only the number of weeks counts.
        let perDay = reminder.quiet == nil ? 1 : max(1, reminder.occurrences(after: now, limit: budget).prefix { $0 < now + 86_400 }.count)
        // The end is free to choose here, so it can suit weeks that follow the phone.
        for days in stride(from: (budget / perDay + 1) * 7, to: 0, by: reminder.quiet == nil ? -7 : -1) {
            let end = calendar.date(byAdding: .day, value: days, to: today)!.addingTimeInterval(-1)
            guard let triggers = packed(reminder, now: now, through: end, budget: budget, onlyFollowing: true),
                  let last = triggers.map(\.lastDate).max() else { continue }
            return (triggers, last)
        }
        return nil
    }
}
