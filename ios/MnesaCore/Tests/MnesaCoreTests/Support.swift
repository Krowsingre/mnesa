import Foundation
import XCTest
@testable import MnesaCore

/// 2026-12-24 09:00:00 GMT, a Thursday.
let nine = Date(timeIntervalSince1970: 1_798_102_800)
func at(_ minutes: Double) -> Date { nine.addingTimeInterval(minutes * 60) }

func draft(_ count: Int, _ unit: TimeUnit, for duration: Span? = nil, title: String = "Drink water") -> ReminderDraft {
    var result = ReminderDraft()
    result.title = title
    result.intervalCount = count
    result.intervalUnit = unit
    result.hasDuration = duration != nil
    if let duration { result.durationCount = duration.count; result.durationUnit = duration.unit }
    return result
}

func reminder(_ count: Int, _ unit: TimeUnit, for duration: Span? = nil) throws -> Reminder {
    try draft(count, unit, for: duration).reminder(editing: nil, now: nine)
}

final class TestClock: @unchecked Sendable {
    var now = nine
}

/// Behaves as iOS did in Stage 0: no error past 64, and the earliest-registered request is dropped.
actor FakeNotifications: NotificationGateway {
    struct Refused: Error {}
    let clock: TestClock
    var allowed = true
    var requests: [(request: ScheduledRequest, added: Date)] = []
    var deliveredAlerts: [DeliveredAlert] = []
    var addCount = 0
    var highest = 0
    /// Where the phone was when a request that follows its clock was added.
    var zones: [String: TimeZone] = [:]
    var failAfter: Int?
    var loseAfter: Int?

    init(_ clock: TestClock) { self.clock = clock }

    func set(allowed: Bool) { self.allowed = allowed }
    func set(failAfter: Int?, loseAfter: Int? = nil) { self.failAfter = failAfter; self.loseAfter = loseAfter; addCount = 0 }
    func deliver(_ id: String, _ date: Date) { deliveredAlerts.append(DeliveredAlert(requestID: id, date: date)) }
    func drop(where match: (String) -> Bool) { requests.removeAll { match($0.request.id) } }

    func isAllowed() async -> Bool { allowed }
    /// What the person answers when asked, and how long that takes.
    var answer: (allowed: Bool, seconds: Double)?
    var questions = 0
    func set(answer: (allowed: Bool, seconds: Double)) { allowed = false; self.answer = answer }
    func askIfNeeded() async {
        guard let answer else { return }
        questions += 1
        allowed = answer.allowed
        clock.now += answer.seconds
        self.answer = nil
    }
    func add(_ request: ScheduledRequest) async throws {
        addCount += 1
        if let failAfter, addCount > failAfter { throw Refused() }
        if let loseAfter, addCount > loseAfter { return }
        expire()
        requests.removeAll { $0.request.id == request.id }
        requests.append((request, clock.now))
        zones[request.id] = QuietHours.phoneZone()
        highest = max(highest, requests.count)
        if requests.count > 64 { requests.removeFirst() }
    }
    func pending() async -> [PendingAlert] {
        expire()
        return requests.map { PendingAlert(id: $0.request.id, fingerprint: $0.request.fingerprint) }
    }
    func delivered() async -> [DeliveredAlert] { deliveredAlerts }
    func removePending(ids: [String]) async { requests.removeAll { ids.contains($0.request.id) } }
    func removeDelivered(ids: [String]) async { deliveredAlerts.removeAll { ids.contains($0.requestID) } }

    func put(_ request: ScheduledRequest, _ added: Date) { requests.append((request, added)) }

    /// iOS may go on listing a request whose week is over.
    var keepsSpent = false
    func set(keepsSpent: Bool) { self.keepsSpent = keepsSpent }

    private func expire() { requests.removeAll {
        switch $0.request.trigger {
        case .once: date($0.request) <= clock.now
        case .clock(let match): match.week != nil && !keepsSpent && next(match, after: clock.now) == nil
        case .every: false
        }
    } }

    private func next(_ match: ClockMatch, after date: Date) -> Date? {
        var calendar = ClockMatch.gmt
        if match.isLocal == true { calendar.timeZone = QuietHours.phoneZone() }
        if let week = match.week {
            // A request without a zone of its own is read with the week rules the phone has now.
            let phone = WeekMatch.phoneWeek()!
            calendar = week.zone.map { WeekMatch.calendar(firstWeekday: week.firstWeekday, minimumDays: week.minimumDays, zone: $0) }
                ?? WeekMatch.calendar(firstWeekday: phone.firstWeekday, minimumDays: phone.minimumDays, zone: QuietHours.phoneZone())
        }
        return calendar.nextDate(after: date, matching: match.fields, matchingPolicy: .nextTime)
    }

    private func date(_ request: ScheduledRequest) -> Date {
        guard request.followsClock == true, let zone = zones[request.id] else { return request.fireDate }
        let moved = request.fireDate.addingTimeInterval(Double(zone.secondsFromGMT(for: request.fireDate)))
        return moved.addingTimeInterval(-Double(QuietHours.phoneZone().secondsFromGMT(for: request.fireDate)))
    }

    /// Every date the held requests would fire on, worked out independently of the planner.
    func firings(through end: Date) -> [Date] {
        expire()
        var dates: [Date] = []
        for (request, added) in requests {
            switch request.trigger {
            case .once: if date(request) <= end { dates.append(date(request)) }
            case .every(let seconds):
                var date = added.wholeSecond.addingTimeInterval(Double(seconds))
                while date <= end { if date > clock.now { dates.append(date) }; date += Double(seconds) }
            case .clock(let match):
                var from = clock.now
                while let date = next(match, after: from), date <= end {
                    dates.append(date)
                    from = date
                }
            }
        }
        return dates.sorted()
    }
}

extension ClockMatch {
    var fields: DateComponents {
        var result = DateComponents()
        result.weekday = weekday; result.hour = hour; result.minute = minute; result.second = second
        result.yearForWeekOfYear = week?.year; result.weekOfYear = week?.number
        return result
    }
}

/// Real files, with switches to make them fail.
final class TestFiles: FileAccess, @unchecked Sendable {
    let disk = DiskFiles()
    var failWrites = false
    var failRenames = false
    var locked = false
    /// Fails every write after this many more.
    var writesLeft: Int?
    func exists(_ url: URL) -> Bool { disk.exists(url) }
    func read(_ url: URL) throws -> Data {
        if locked { throw CocoaError(.fileReadNoPermission) }
        return try disk.read(url)
    }
    func write(_ data: Data, to url: URL) throws {
        if let left = writesLeft { if left == 0 { throw CocoaError(.fileWriteOutOfSpace) }; writesLeft = left - 1 }
        if failWrites { throw CocoaError(.fileWriteOutOfSpace) }
        try disk.write(data, to: url)
    }
    func rename(_ source: URL, to destination: URL) throws {
        if failRenames { throw CocoaError(.fileWriteUnknown) }
        try disk.rename(source, to: destination)
    }
}

func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("mnesa-\(UUID().uuidString)")
}

struct UnexpectedChoice: Error {}

struct Rig {
    let clock = TestClock()
    let files = TestFiles()
    let folder = temporaryFolder()
    let phone: FakeNotifications
    var engine: ReminderEngine

    init() async {
        phone = FakeNotifications(clock)
        engine = ReminderEngine(directory: folder, files: files, gateway: phone, clock: { [clock] in clock.now })
        await engine.start()
    }
    /// A new process reading the same files.
    mutating func relaunch() async {
        engine = ReminderEngine(directory: folder, files: files, gateway: phone, clock: { [clock] in clock.now })
        await engine.start()
    }
    @discardableResult
    func save(_ draft: ReminderDraft, editing id: UUID? = nil, _ resolution: ScheduleResolution = .ask) async throws -> SchedulePlan {
        guard case .done(let plan) = try await engine.perform(.save(draft, editing: id), resolution: resolution) else {
            throw UnexpectedChoice()
        }
        return plan
    }
    func ids() async -> Set<String> { Set(await phone.pending().map(\.id)) }
}
