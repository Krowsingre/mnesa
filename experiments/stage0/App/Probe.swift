import SwiftUI
import UserNotifications

/// Each slot is one repeating GMT calendar request. Returns nil when no period fits.
func clockPattern(anchor: Date, interval: Int) -> [DateComponents]? {
    guard let period = [60, 3600, 86_400, 604_800].first(where: { $0 % interval == 0 }) else { return nil }
    var gmt = Calendar(identifier: .gregorian)
    gmt.timeZone = TimeZone(secondsFromGMT: 0)!
    return (0..<(period / interval)).map { slot in
        let all = gmt.dateComponents([.weekday, .hour, .minute, .second],
                                     from: anchor.addingTimeInterval(Double(slot * interval)))
        var c = DateComponents()
        c.calendar = gmt
        c.timeZone = gmt.timeZone
        c.second = all.second
        if period >= 3600 { c.minute = all.minute }
        if period >= 86_400 { c.hour = all.hour }
        if period >= 604_800 { c.weekday = all.weekday }
        return c
    }
}

final class Probe: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Probe()
    let center = UNUserNotificationCenter.current()
    @Published var status = "idle"
    private var presented: [[String: Any]] = []

    private func write(_ name: String, _ value: Any) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        try! data.write(to: dir.appendingPathComponent(name + ".json"), options: .atomic)
    }
    @MainActor private func say(_ s: String) { status = s }

    @Published var authorized = false
    func authorize() async {
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        await MainActor.run { authorized = ok }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        let row: [String: Any] = ["id": n.request.identifier, "date": n.date.timeIntervalSince1970, "seen": Date().timeIntervalSince1970]
        await MainActor.run {
            presented.append(row)
            write("foreground-\(Int(UserDefaults.standard.double(forKey: "anchor")))", ["anchor": UserDefaults.standard.double(forKey: "anchor"), "events": presented])
        }
        return []
    }

    private func content(_ text: String) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent(); c.title = "Stage 0"; c.body = text; c.sound = .default; return c
    }
    private func clear() async {
        center.removeAllPendingNotificationRequests(); center.removeAllDeliveredNotifications()
        for _ in 0..<50 {
            if await center.pendingNotificationRequests().isEmpty { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
    private func add(_ id: String, _ t: UNNotificationTrigger, _ text: String = "probe") async -> String? {
        do { try await center.add(UNNotificationRequest(identifier: id, content: content(text), trigger: t)); return nil }
        catch { return String(describing: error) }
    }
    private func after(_ s: Double, repeats: Bool = false) -> UNTimeIntervalNotificationTrigger {
        UNTimeIntervalNotificationTrigger(timeInterval: s, repeats: repeats)
    }

    // MARK: Capacity

    private func fill(_ items: [(String, UNNotificationTrigger)]) async -> [String: Any] {
        await clear()
        var errors: [String] = []
        for (id, t) in items { if let e = await add(id, t) { errors.append(id + ": " + e) } }
        try? await Task.sleep(for: .seconds(1))
        let ids = await center.pendingNotificationRequests().map(\.identifier).sorted()
        return ["requested": items.count, "pending": ids.count, "errors": errors, "survivors": ids]
    }

    func capacity() async {
        await say("running")
        await authorize()
        var out: [String: Any] = [:]
        let auth = await center.notificationSettings().authorizationStatus
        out["authorization"] = auth.rawValue
        let shots = (1...100).map { (String(format: "shot%03d", $0), after(Double(3600 + $0 * 60)) as UNNotificationTrigger) }
        out["oneShots_soonestFirst"] = await fill(shots)
        out["oneShots_latestFirst"] = await fill(shots.reversed())
        out["repeatingInterval"] = await fill((1...100).map { (String(format: "rep%03d", $0), after(Double(3600 + $0 * 60), repeats: true)) })
        let hourly = clockPattern(anchor: Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970)), interval: 60)!
        out["repeatingCalendar"] = await fill((0..<100).map {
            var c = hourly[0]; c.second = $0 % 60; c.minute = ($0 * 7) % 60; c.hour = $0 % 24
            return (String(format: "cal%03d", $0), UNCalendarNotificationTrigger(dateMatching: c, repeats: true)) })
        let farRepeats = (1...20).map { (String(format: "rep%03d", $0), after(Double(500_000 + $0), repeats: true) as UNNotificationTrigger) }
        out["laterRepeatsThenSoonerShots"] = await fill(farRepeats + shots.prefix(60))
        out["soonerShotsThenLaterRepeats"] = await fill(Array(shots.prefix(60)) + farRepeats)

        await clear()
        _ = await add("same", after(3600), "old"); _ = await add("other", after(3600), "other")
        _ = await add("same", after(1800), "new")
        let replaced = await center.pendingNotificationRequests()
        out["replace"] = ["count": replaced.count, "body": replaced.first { $0.identifier == "same" }?.content.body ?? "missing"]
        center.removePendingNotificationRequests(withIdentifiers: ["same"])
        try? await Task.sleep(for: .seconds(1))
        out["removeOne"] = await center.pendingNotificationRequests().map(\.identifier)

        // Replacing one request while the list is full must not displace another.
        let full = shots.prefix(64)
        _ = await fill(Array(full))
        _ = await add("shot010", after(9000), "replaced")
        try? await Task.sleep(for: .seconds(1))
        let afterReplace = await center.pendingNotificationRequests()
        out["replaceWhenFull"] = ["pending": afterReplace.count, "missing": full.map(\.0).filter { id in !afterReplace.contains { $0.identifier == id } },
                                  "body": afterReplace.first { $0.identifier == "shot010" }?.content.body ?? "missing"]
        // One request over the limit: which one goes?
        _ = await add("extra", after(9999))
        try? await Task.sleep(for: .seconds(1))
        let afterExtra = await center.pendingNotificationRequests().map(\.identifier)
        out["oneOverLimit_missing"] = (full.map(\.0) + ["extra"]).filter { !afterExtra.contains($0) }

        var grid: [[String: Any]] = []
        for interval in [10, 15, 20, 30, 60, 300, 1800, 2700, 3600, 7200, 86_400, 604_800] {
            let anchor = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
            let dates = clockPattern(anchor: anchor, interval: interval)!
                .compactMap { UNCalendarNotificationTrigger(dateMatching: $0, repeats: true).nextTriggerDate() }.sorted()
            let expected = (1...dates.count).map { anchor.timeIntervalSince1970 + Double($0 * interval) }
            let worst = zip(dates, expected).map { abs($0.timeIntervalSince1970 - $1) }.max() ?? -1
            grid.append(["interval": interval, "slots": dates.count, "worstErrorSeconds": worst])
        }
        out["clockPatternDates"] = grid

        await clear()
        _ = await add("edit", after(120, repeats: true), "before")
        let start = Date()
        try? await Task.sleep(for: .seconds(10))
        _ = await add("edit", after(120, repeats: true), "after")
        let next = await center.pendingNotificationRequests().first.flatMap { ($0.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate() }
        out["editedSimpleRepeat_nextDueAfterOriginalStart"] = next?.timeIntervalSince(start) ?? -1
        await clear()
        write("capacity", out)
        await say("done")
    }

    // MARK: Delivery

    func deliver() async {
        await say("running")
        await authorize(); await clear()
        await MainActor.run { presented = [] }
        let anchor = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        UserDefaults.standard.set(anchor.timeIntervalSince1970, forKey: "anchor")
        for interval in [10, 15, 20, 30, 60] {
            for (i, c) in clockPattern(anchor: anchor, interval: interval)!.enumerated() {
                _ = await add("cal\(interval)-\(i)", UNCalendarNotificationTrigger(dateMatching: c, repeats: true), "cal \(interval)")
            }
        }
        _ = await add("simple60", after(60, repeats: true), "simple 60")
        await say("delivering")
    }

    /// Gives every alert its own request, so each one stays in Notification Center and can be confirmed.
    /// 60 alerts under a minute apart, 48 five-minute alerts (4 hours) or 16 half-hour alerts (8 hours).
    func confirmable(interval: Int, condition: String) async {
        await say("starting")
        await authorize(); await clear()
        let count = interval <= 60 ? 60 : (interval == 300 ? 48 : 16)
        let anchor = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        var gmt = Calendar(identifier: .gregorian); gmt.timeZone = TimeZone(secondsFromGMT: 0)!
        for n in 1...count {
            var c = gmt.dateComponents([.hour, .minute, .second], from: anchor.addingTimeInterval(Double(n * interval)))
            c.calendar = gmt; c.timeZone = gmt.timeZone
            _ = await add(String(format: "n%02d", n), UNCalendarNotificationTrigger(dateMatching: c, repeats: true), "\(interval)s test, alert \(n) of \(count)")
        }
        let registered = await center.pendingNotificationRequests().count
        let d = UserDefaults.standard
        d.set(anchor.timeIntervalSince1970, forKey: "anchor"); d.set(interval, forKey: "interval")
        d.set(count, forKey: "count"); d.set(condition, forKey: "condition")
        let end = anchor.addingTimeInterval(Double(count * interval)).formatted(date: .omitted, time: .standard)
        await say("\(registered) of \(count) registered. Come back after \(end) and tap Finish.")
    }

    func finish() async {
        let d = UserDefaults.standard
        let interval = d.integer(forKey: "interval"), count = d.integer(forKey: "count")
        guard interval > 0 else { await say("No test is running."); return }
        let anchor = d.double(forKey: "anchor"), now = Date().timeIntervalSince1970
        let delivered = await center.deliveredNotifications()
        let pending = await center.pendingNotificationRequests().count
        let device = await MainActor.run { (UIDevice.current.systemVersion, UIDevice.current.batteryLevel) }
        let seen = Set(delivered.map(\.request.identifier) + presented.compactMap { $0["id"] as? String })
        let due = (1...count).filter { anchor + Double($0 * interval) <= now }
        let missing = due.map { String(format: "n%02d", $0) }.filter { !seen.contains($0) }
        let name = "\(d.string(forKey: "condition") ?? "test")-\(interval)s-\(Int(anchor))".replacingOccurrences(of: " ", with: "_")
        write(name, ["anchor": anchor, "interval": interval, "finishedAt": now, "ios": device.0, "battery": device.1,
                     "pending": pending, "due": due.count, "missing": missing, "presentedInApp": presented,
                     "delivered": delivered.map { ["id": $0.request.identifier, "date": $0.date.timeIntervalSince1970] }])
        await clear()
        d.removeObject(forKey: "interval")
        await MainActor.run { presented = [] }
        await say("\(due.count - missing.count) of \(due.count) confirmed. Saved.")
    }

    var savedFiles: [URL] {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
    }

    func collect(_ name: String) async {
        let delivered = await center.deliveredNotifications().map { ["id": $0.request.identifier, "date": $0.date.timeIntervalSince1970] as [String: Any] }
        let pending = await center.pendingNotificationRequests().map(\.identifier).sorted()
        write(name, ["anchor": UserDefaults.standard.double(forKey: "anchor"), "collectedAt": Date().timeIntervalSince1970,
                     "delivered": delivered, "pending": pending])
        await say("collected")
    }
}
