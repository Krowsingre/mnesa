import Foundation

/// Hours of every day, in the phone's own time zone, in which a reminder stays silent. They can run past midnight.
/// An alert exactly at the end is delivered again.
public struct QuietHours: Codable, Equatable, Sendable {
    /// Minutes after midnight.
    public var start: Int
    public var end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }

    /// Only tests replace this.
    nonisolated(unsafe) static var phoneZone: () -> TimeZone = { .current }

    func contains(minute: Int) -> Bool {
        start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    private static let day = 86_400
    private static func wrap(_ seconds: Int) -> Int { (seconds % day + day) % day }

    /// Seconds from `date` to the next time the clock shows `minute`, or 0 when it does now.
    private func seconds(from date: Date, to minute: Int, _ zone: TimeZone) -> Int {
        let local = Int(date.timeIntervalSince1970.rounded(.down)) + zone.secondsFromGMT(for: date)
        return Self.wrap(minute * 60 - local)
    }

    /// The clock can change on the way, so the difference is taken out again.
    private func move(_ date: Date, by seconds: Int, _ zone: TimeZone) -> Date {
        let target = date.addingTimeInterval(Double(seconds))
        return target.addingTimeInterval(Double(zone.secondsFromGMT(for: date) - zone.secondsFromGMT(for: target)))
    }

    /// The quiet period around `date`, or nil when alerts are allowed then.
    func period(around date: Date, in zone: TimeZone = phoneZone()) -> (start: Date, end: Date)? {
        let length = Self.wrap((end - start) * 60), left = seconds(from: date, to: end, zone)
        guard left > 0, left <= length else { return nil }
        return (move(date, by: left - length, zone), move(date, by: left, zone))
    }

    func nextStart(after date: Date, in zone: TimeZone = phoneZone()) -> Date {
        move(date, by: seconds(from: date, to: start, zone), zone)
    }
}

extension Reminder {
    /// The first due date from `date` on that is not in the quiet hours. Nil when there is none in sight.
    func allowed(from date: Date) -> Date? {
        guard let quiet else { return date }
        let step = Double(intervalSeconds)
        var date = date
        for _ in 0..<1000 {
            guard let period = quiet.period(around: date) else { return date }
            date += max(1, (period.end.timeIntervalSince(date) / step).rounded(.up)) * step
        }
        return nil
    }

    /// The same, looking back.
    func allowed(before date: Date, after earlier: Date) -> Date? {
        guard let quiet else { return date }
        let step = Double(intervalSeconds)
        var date = date
        while date > earlier {
            guard let period = quiet.period(around: date) else { return date }
            date -= max(1, (date.timeIntervalSince(period.start) / step).rounded(.down) + 1) * step
        }
        return nil
    }
}
