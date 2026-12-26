import EventKit
import SwiftUI
import UserNotifications

/// A throwaway app that measures what iOS lets an app do between alerts. It is not Mnesa.
@main struct LabApp: App {
    @UIApplicationDelegateAdaptor(Delegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @State private var status = "idle"

    var body: some Scene {
        WindowGroup {
            VStack {
                Text(status).accessibilityIdentifier("status")
            }
            .task {
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-alerts") { await Alerts.start(); status = "alerts set" }
                if arguments.contains("-weeks") { await Weeks.probe(); status = "weeks set" }
                if arguments.contains("-days") { await Weeks.days(); status = "days set" }
                if arguments.contains("-journey") { await Weeks.journey(); status = "journey set" }
                if arguments.contains("-arrived") { await Weeks.arrivals(); status = "watching" }
                if arguments.contains("-calendar") { await CalendarProbe.run(); status = "calendar done" }
            }
            // Ends the app the way iOS does when it needs the memory: the process is simply gone.
            .onChange(of: phase) {
                guard phase == .background, ProcessInfo.processInfo.arguments.contains("-quit") else { return }
                Log.add(["event": "process ends"])
                exit(0)
            }
        }
    }
}

enum Log {
    static let url = URL.documentsDirectory.appending(path: "log.jsonl")
    static func add(_ entry: [String: Any]) {
        var entry = entry
        entry["at"] = (Date().timeIntervalSince1970 * 10).rounded() / 10
        let line = try! JSONSerialization.data(withJSONObject: entry, options: .sortedKeys) + Data("\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(line); try? handle.close() } else { try? line.write(to: url) }
    }
}

final class Delegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let started = Date()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        _ = Self.started
        UNUserNotificationCenter.current().delegate = self
        Alerts.registerCategory()
        Log.add(["event": "launch", "state": application.applicationState.rawValue])
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        Log.add(["event": "arrived", "id": notification.request.identifier, "time": Weeks.text(notification.date)])
        done([.list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let state = await UIApplication.shared.applicationState.rawValue
        Log.add(["event": "response begins", "action": response.actionIdentifier, "state": state])
        let before = await center.pendingNotificationRequests().count
        await Alerts.refill()
        let after = await center.pendingNotificationRequests().count
        Log.add(["event": "response", "action": response.actionIdentifier, "id": response.notification.request.identifier, "state": state,
                 "sinceLaunch": (Date().timeIntervalSince(Self.started) * 100).rounded() / 100, "pendingBefore": before, "pendingAfter": after])
    }
}

enum Alerts {
    static let wanted = 40

    static func registerCategory() {
        let actions = ["Done", "Pause", "Stop"].map { UNNotificationAction(identifier: $0, title: $0) }
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "lab", actions: actions, intentIdentifiers: [], options: .customDismissAction)])
    }

    static func start() async {
        let center = UNUserNotificationCenter.current()
        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        UserDefaults.standard.set(0, forKey: "next")
        await refill()
        Log.add(["event": "start", "allowed": allowed, "pending": await center.pendingNotificationRequests().count])
    }

    /// One alert every 15 seconds. Each refill continues exactly where the last one stopped.
    static func refill() async {
        let center = UNUserNotificationCenter.current(), defaults = UserDefaults.standard
        let interval = 15.0
        var next = defaults.double(forKey: "next")
        if next == 0 { next = Date().timeIntervalSince1970.rounded(.up) + interval }
        var missing = wanted - (await center.pendingNotificationRequests().count)
        while missing > 0 {
            let content = UNMutableNotificationContent()
            content.title = "Lab alert"
            content.body = "Number \(Int(next) % 100_000)"
            content.categoryIdentifier = "lab"
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: next))
            try? await center.add(UNNotificationRequest(identifier: "lab.\(Int(next))", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            next += interval
            missing -= 1
        }
        defaults.set(next, forKey: "next")
    }
}

/// Everything goes into a calendar of its own, which is deleted at the end, except one event that has to deliver.
enum CalendarProbe {
    static func run() async {
        let store = EKEventStore()
        let allowed = (try? await store.requestFullAccessToEvents()) ?? false
        Log.add(["event": "calendar access", "allowed": allowed, "sources": store.sources.map { "\($0.title):\($0.sourceType.rawValue)" }])
        guard allowed, let found = store.sources.first(where: { $0.sourceType == .local }) ?? store.defaultCalendarForNewEvents?.source ?? store.sources.first else { return }
        let source = found.sourceIdentifier

        func calendar(_ title: String) throws -> EKCalendar {
            let calendar = EKCalendar(for: .event, eventStore: store)
            calendar.title = title
            calendar.source = store.sources.first { $0.sourceIdentifier == source } ?? store.defaultCalendarForNewEvents?.source
            try store.saveCalendar(calendar, commit: true)
            return calendar
        }
        func measure(_ name: String, _ work: () throws -> [String: Any]) {
            let begin = Date()
            var entry: [String: Any] = ["event": name]
            do { entry.merge(try work()) { $1 } } catch { entry["error"] = "\(error)" }
            entry["seconds"] = (Date().timeIntervalSince(begin) * 100).rounded() / 100
            Log.add(entry)
        }
        let phone = Calendar.current
        let day = phone.startOfDay(for: Date()).addingTimeInterval(86_400)
        /// Counts what the store really holds, 1 month at a time.
        func dates(_ calendar: EKCalendar, months: Int) -> [Date] {
            var result: [Date] = []
            for month in 0..<months {
                let from = phone.date(byAdding: .month, value: month, to: day)!, to = phone.date(byAdding: .month, value: month + 1, to: day)!
                result += store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: [calendar])).map(\.startDate).filter { $0 >= from && $0 < to }
            }
            return result.sorted()
        }

        if !ProcessInfo.processInfo.arguments.contains("-delivery") {
        measure("16 daily series for a year") {
            let target = try calendar("Lab series")
            let end = phone.date(byAdding: .day, value: 365, to: day)!
            for hour in 7...22 {
                let event = EKEvent(eventStore: store)
                event.calendar = target
                event.title = "Hourly"
                event.startDate = phone.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
                event.endDate = event.startDate
                event.addAlarm(EKAlarm(relativeOffset: 0))
                event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(end: end)))
                try store.save(event, span: .futureEvents, commit: false)
            }
            try store.commit()
            let all = dates(target, months: 14)
            let hours = Set(all.map { phone.component(.hour, from: $0) }).sorted()
            let result: [String: Any] = ["count": all.count, "expected": 16 * 365, "hours": hours, "first": "\(all.first ?? .distantPast)", "last": "\(all.last ?? .distantPast)"]
            try store.removeCalendar(target, commit: true)
            return result
        }
        for (count, step, repeats) in [(1, 3600.0, true), (2, 3600, true), (3, 3600, true), (16, 3600, true), (16, 3600, false), (960, 60, true)] {
            measure("one event, \(count) alarms, repeats \(repeats)") {
                let target = try calendar("Lab alarms")
                defer { try? store.removeCalendar(target, commit: true) }
                let event = EKEvent(eventStore: store)
                event.calendar = target
                event.title = "Alarms"
                event.startDate = phone.date(bySettingHour: 7, minute: 0, second: 0, of: day)!
                event.endDate = event.startDate.addingTimeInterval(60)
                for index in 0..<count { event.addAlarm(EKAlarm(relativeOffset: Double(index) * step)) }
                if repeats { event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 30))) }
                let before = event.alarms?.count ?? 0
                try store.save(event, span: .futureEvents, commit: true)
                let after = event.alarms?.count ?? 0
                // Read again from the calendar itself, not from the object that was just saved.
                store.reset()
                let read = store.events(matching: store.predicateForEvents(withStart: day, end: day.addingTimeInterval(2 * 86_400), calendars: store.calendars(for: .event).filter { $0.title == "Lab alarms" }))
                return ["set": before, "afterSave": after, "events": read.count, "kept": read.map { $0.alarms?.count ?? 0 },
                        "last": read.first?.alarms?.map(\.relativeOffset).max() ?? -1]
            }
        }
        }
        measure("delivery") {
            for calendar in store.calendars(for: .event) where calendar.title.hasPrefix("Lab") { try? store.removeCalendar(calendar, commit: true) }
            let target = try calendar("Lab delivery")
            let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 60).rounded(.up) * 60 + 240)
            // Five series a minute apart, then one event whose three alarms are a minute apart.
            for index in 0..<5 {
                let event = EKEvent(eventStore: store)
                event.calendar = target
                event.title = "Lab series \(index)"
                event.startDate = start.addingTimeInterval(Double(index) * 60)
                event.endDate = event.startDate
                event.addAlarm(EKAlarm(relativeOffset: 0))
                event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 2)))
                try store.save(event, span: .futureEvents, commit: true)
            }
            let event = EKEvent(eventStore: store)
            event.calendar = target
            event.title = "Lab many alarms"
            event.startDate = start
            event.endDate = start.addingTimeInterval(60)
            for index in 5..<8 { event.addAlarm(EKAlarm(relativeOffset: Double(index) * 60)) }
            event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 2)))
            try store.save(event, span: .futureEvents, commit: true)
            return ["start": start.timeIntervalSince1970]
        }
    }
}
