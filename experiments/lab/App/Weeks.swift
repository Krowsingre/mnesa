import Foundation
import UserNotifications

/// Can a repeating request end by itself? A week of a year is a period that iOS may match every day in, and never again after it.
enum Weeks {
    static func text(_ date: Date?, _ zone: TimeZone = .current) -> String {
        guard let date else { return "none" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "EEE yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }

    /// A calendar whose weeks start on the weekday of `day`.
    static func calendar(startingOn day: Date, _ zone: TimeZone) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = zone
        result.firstWeekday = result.component(.weekday, from: day)
        result.minimumDaysInFirstWeek = 1
        return result
    }

    /// The week that contains `day`, with the time fields to match in it.
    static func week(of day: Date, _ calendar: Calendar, hour: Int? = nil, minute: Int? = nil, second: Int = 0, pinned: Bool = true) -> DateComponents {
        var result = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: day)
        result.calendar = calendar
        if pinned { result.timeZone = calendar.timeZone }
        result.hour = hour
        result.minute = minute
        result.second = second
        return result
    }

    static func allow() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound, .provisional])) ?? false
        for arrived in await center.deliveredNotifications().sorted(by: { $0.date < $1.date }) { Log.add(["event": "delivered", "id": arrived.request.identifier, "time": text(arrived.date)]) }
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        try? await Task.sleep(for: .seconds(2))
        return allowed
    }

    static func add(_ id: String, _ parts: DateComponents) async {
        let content = UNMutableNotificationContent()
        content.title = id
        do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: true))) } catch { Log.add(["event": "refused", "id": id, "error": "\(error)"]) }
    }

    /// Every date the phone's own date code finds, and what iOS says it holds.
    static func report() async {
        for request in await UNUserNotificationCenter.current().pendingNotificationRequests().sorted(by: { $0.identifier < $1.identifier }) {
            guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { continue }
            let parts = trigger.dateComponents, calendar = parts.calendar ?? .current
            var plain = parts
            plain.calendar = nil
            plain.timeZone = nil
            var dates: [Date] = [], from = Date()
            while dates.count < 400, let next = calendar.nextDate(after: from, matching: plain, matchingPolicy: .nextTime) { dates.append(next); from = next }
            Log.add(["event": "held", "id": request.identifier, "repeats": trigger.repeats, "next": text(trigger.nextTriggerDate()), "firstWeekday": parts.calendar?.firstWeekday ?? -1,
                     "count": dates.count, "first": text(dates.first), "last": text(dates.last), "week": "\(parts.yearForWeekOfYear ?? 0)-\(parts.weekOfYear ?? 0)"])
        }
    }

    /// A week that ends in about four minutes and one that starts then. Each may fire every minute, but only inside its own week.
    static func probe() async {
        let allowed = await allow(), now = Date()
        // A zone in which midnight comes at the wanted moment, on a whole minute.
        let end = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.up) * 60 + 240)
        let zone = TimeZone(secondsFromGMT: { let s = 86_400 - Int(end.timeIntervalSince1970) % 86_400; return s > 43_200 ? s - 86_400 : s }())!
        let weeks = calendar(startingOn: end, zone)
        await add("ending week, every minute", week(of: end.addingTimeInterval(-3600), weeks))
        await add("starting week, every minute", week(of: end.addingTimeInterval(3600), weeks))
        let last = weeks.dateComponents([.hour, .minute], from: end.addingTimeInterval(-120)), first = weeks.dateComponents([.hour, .minute], from: end.addingTimeInterval(120))
        await add("ending week, last daily time", week(of: end.addingTimeInterval(-3600), weeks, hour: last.hour, minute: last.minute, second: 20))
        await add("ending week, time after the end", week(of: end.addingTimeInterval(-3600), weeks, hour: first.hour, minute: first.minute, second: 20))
        await add("starting week, first daily time", week(of: end.addingTimeInterval(3600), weeks, hour: first.hour, minute: first.minute, second: 20))
        // On the phone's own clock, as down time needs it.
        let today = calendar(startingOn: now, .autoupdatingCurrent)
        await add("floating week, daily 19:13", week(of: now, today, hour: 19, minute: 13, pinned: false))
        await add("floating week, every hour", week(of: now, today, minute: 13, pinned: false))
        for start in 1...7 {
            var other = Calendar(identifier: .gregorian)
            other.firstWeekday = start
            other.minimumDaysInFirstWeek = 1
            await add("week starting on \(start), daily", week(of: now.addingTimeInterval(7 * 86_400), other, hour: 9, minute: 30, pinned: false))
        }
        var month = DateComponents()
        (month.year, month.month, month.hour, month.minute, month.second) = (2027, 1, 9, 30, 0)
        await add("year and month, daily", month)
        var year = week(of: now.addingTimeInterval(20 * 86_400), today, hour: 9, minute: 30, pinned: false)
        year.weekOfYear = nil
        await add("a whole year, daily", year)
        Log.add(["event": "probe", "allowed": allowed, "boundary": text(end), "zone": zone.secondsFromGMT(), "phoneWeekStartsOn": Calendar.current.firstWeekday, "region": Locale.current.identifier])
        await report()
    }

    /// The reported reminder: every hour for 7 days, silent from 23:00 to 07:00. One request for each time of day.
    static func days() async {
        let allowed = await allow(), start = Date(), phone = Calendar.current
        let minute = phone.component(.minute, from: start)
        for hour in 7...22 {
            let first = phone.nextDate(after: start, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)!
            await add("hour \(hour)", week(of: first, calendar(startingOn: first, .autoupdatingCurrent), hour: hour, minute: minute, pinned: false))
        }
        Log.add(["event": "days", "allowed": allowed, "start": text(start)])
        await report()
    }

    /// Set on one side of the world, for clock times that come soon on the other side. Only a request that follows the phone's clock can arrive after the journey.
    static func journey() async {
        _ = await allow()
        let there = TimeZone(identifier: "Asia/Tokyo")!, now = Date()
        for wait in stride(from: 10, through: 18, by: 4) {
            var wall = Calendar(identifier: .gregorian)
            wall.timeZone = there
            let time = wall.dateComponents([.hour, .minute], from: now.addingTimeInterval(Double(wait * 60)))
            func calendar(_ zone: TimeZone) -> Calendar {
                var result = Self.calendar(startingOn: now, zone)
                // Tokyo is a day ahead for part of the day. This week holds today in both places.
                result.firstWeekday = (result.firstWeekday + 4) % 7 + 1
                return result
            }
            await add("\(wait) following calendar", week(of: now, calendar(.autoupdatingCurrent), hour: time.hour, minute: time.minute, pinned: false))
            await add("\(wait) fixed calendar", week(of: now, calendar(TimeZone(identifier: TimeZone.current.identifier)!), hour: time.hour, minute: time.minute, pinned: false))
            await add("\(wait) following zone", { var parts = week(of: now, calendar(.autoupdatingCurrent), hour: time.hour, minute: time.minute, pinned: false); parts.timeZone = .autoupdatingCurrent; return parts }())
            await add("\(wait) no calendar", { var parts = week(of: now, .current, hour: time.hour, minute: time.minute, pinned: false); parts.calendar = nil; return parts }())
            await add("\(wait) every day", DateComponents(hour: time.hour, minute: time.minute, second: 0))
        }
        Log.add(["event": "journey", "zone": TimeZone.current.identifier])
        await report()
    }

    static func arrivals() async {
        Log.add(["event": "look", "zone": TimeZone.current.identifier])
        await report()
        for arrived in await UNUserNotificationCenter.current().deliveredNotifications().sorted(by: { $0.date < $1.date }) { Log.add(["event": "delivered", "id": arrived.request.identifier, "time": text(arrived.date)]) }
    }
}
