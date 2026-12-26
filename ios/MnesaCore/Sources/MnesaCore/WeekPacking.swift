import Foundation

/// One week of one year. A repeating request that names it fires at its clock times inside that week and never again,
/// so it ends by itself. iOS cannot do that with a year and a month, which match only once.
public struct WeekMatch: Codable, Equatable, Hashable, Sendable {
    public var year: Int
    public var number: Int
    /// The weekday this week starts on, from 1 for Sunday. It does not depend on the phone's region.
    public var firstWeekday: Int
    /// The distance from GMT in seconds of the place whose midnight ends the week. Nil when the week follows the phone's clock.
    public var offset: Int?
    /// The last alert.
    public var last: Date

    /// A calendar in which this week has this number.
    static func calendar(firstWeekday: Int, zone: TimeZone) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = zone
        result.firstWeekday = firstWeekday
        result.minimumDaysInFirstWeek = 1
        return result
    }
}

/// Covers a long list of alerts with requests that repeat inside a single week. Nothing is added to or left out of the list.
extension SchedulePlanner {
    private static let week = 604_800.0

    /// Requests for every alert through `end`, or nil when more than `budget` are needed.
    func packed(_ reminder: Reminder, now: Date, through end: Date, budget: Int) -> [RequestTrigger]? {
        reminder.quiet == nil ? packedAroundTheClock(reminder, now: now, through: end, budget: budget)
            : packedWithQuietHours(reminder, now: now, through: end, budget: budget)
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
        let calendar = WeekMatch.calendar(firstWeekday: WeekMatch.calendar(firstWeekday: 1, zone: zone).component(.weekday, from: boundary), zone: zone)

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
                    week: WeekMatch(year: name.yearForWeekOfYear!, number: name.weekOfYear!, firstWeekday: calendar.firstWeekday, offset: offset, last: date))))
            }
        }
        return triggers
    }

    /// With down time the weeks follow the phone's clock. A time of day that does not happen on every day left of a week gets single alerts.
    private func packedWithQuietHours(_ reminder: Reminder, now: Date, through end: Date, budget: Int) -> [RequestTrigger]? {
        // A request covers at most seven alerts here.
        let dates = Array(reminder.occurrences(after: now, limit: budget * 7 + 1).prefix { $0 <= end })
        guard !dates.isEmpty, dates.count <= budget * 7, 86_400 % reminder.intervalSeconds == 0 else { return nil }
        let wanted = Set(dates), zone = QuietHours.phoneZone()
        var best: [RequestTrigger]?
        // Any weekday can start the week. The best one leaves the fewest single alerts.
        for firstWeekday in 1...7 {
            let calendar = WeekMatch.calendar(firstWeekday: firstWeekday, zone: zone)
            var groups: [DateComponents: [Date]] = [:], order: [DateComponents] = []
            for date in dates {
                let key = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear, .hour, .minute, .second], from: date)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(date)
            }
            guard order.count <= min(budget, (best?.count ?? .max) - 1) else { continue }
            var triggers: [RequestTrigger] = []
            for key in order {
                let group = groups[key]!
                if group.count > 1, Self.fires(key, calendar, after: now) == group {
                    triggers.append(.clock(ClockMatch(hour: key.hour, minute: key.minute, second: key.second!, isLocal: true, week: WeekMatch(
                        year: key.yearForWeekOfYear!, number: key.weekOfYear!, firstWeekday: firstWeekday, last: group.last!))))
                } else {
                    triggers += group.filter(wanted.contains).map(RequestTrigger.once)
                }
            }
            if triggers.count <= budget, triggers.count < best?.count ?? .max { best = triggers }
        }
        return best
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

    /// As many whole weeks as `budget` allows, for a reminder that cannot be set in full.
    func packedStart(_ reminder: Reminder, now: Date, budget: Int) -> (triggers: [RequestTrigger], through: Date)? {
        let calendar = WeekMatch.calendar(firstWeekday: 1, zone: QuietHours.phoneZone())
        for weeks in stride(from: budget, to: 0, by: -1) {
            let end = calendar.date(byAdding: .day, value: 7 * weeks, to: calendar.startOfDay(for: now))!.addingTimeInterval(-1)
            guard let triggers = packed(reminder, now: now, through: end, budget: budget) else { continue }
            let last = triggers.map { trigger -> Date in
                switch trigger {
                case .once(let date): date
                case .clock(let match): match.week?.last ?? .distantPast
                case .every: .distantPast
                }
            }.max()!
            return (triggers, last)
        }
        return nil
    }
}
