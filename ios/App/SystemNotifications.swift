import MnesaCore
import UIKit
import UserNotifications

/// The real iPhone notifications.
struct SystemNotifications: NotificationGateway {
    private static let fingerprintKey = "fingerprint"
    private static let category = "reminder"
    private var center: UNUserNotificationCenter { .current() }

    func isAllowed() async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    func askIfNeeded() async {
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    enum Action: String, CaseIterable { case okay = "Okay", pause = "Pause", stop = "Stop" }

    /// Buttons that work without opening Mnesa. Each of them, and clearing the alert, lets Mnesa add more alerts.
    static func registerCategory() {
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: Action.allCases.map { UNNotificationAction(identifier: $0.rawValue, title: $0.rawValue) }, intentIdentifiers: [], options: .customDismissAction)])
    }

    func add(_ request: ScheduledRequest) async throws {
        // Its time came while the schedule was being set. The next one follows as planned.
        guard request.isExpected(at: Date()) else { return }
        let content = UNMutableNotificationContent()
        content.title = request.content.title
        content.body = request.content.body
        content.sound = request.content.sound == .standard ? .default : nil
        content.interruptionLevel = request.content.interruption == .passive ? .passive : .active
        content.categoryIdentifier = Self.category
        content.userInfo = [Self.fingerprintKey: request.fingerprint]
        try await center.add(UNNotificationRequest(identifier: request.id, content: content, trigger: Self.trigger(request.trigger, followsClock: request.followsClock == true)))
    }

    static func trigger(_ trigger: RequestTrigger, followsClock: Bool = false) -> UNNotificationTrigger {
        switch trigger {
        case .every(let seconds):
            return UNTimeIntervalNotificationTrigger(timeInterval: Double(seconds), repeats: true)
        case .clock(let match):
            return UNCalendarNotificationTrigger(dateMatching: match.components, repeats: true)
        case .once(let date):
            // Without a calendar of its own a request follows the phone, so the phone has to count years the same way.
            if followsClock, Calendar.current.identifier == .gregorian {
                let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
                // In the hour that a clock change repeats, the clock alone does not tell which of the two is meant.
                if Calendar(identifier: .gregorian).date(from: parts) == date { return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false) }
            }
            // Fixed to GMT, so a time zone change does not move it.
            var gmt = Calendar(identifier: .gregorian)
            gmt.timeZone = TimeZone(secondsFromGMT: 0)!
            var parts = gmt.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            parts.calendar = gmt
            parts.timeZone = gmt.timeZone
            return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        }
    }

    func pending() async -> [PendingAlert] {
        await center.pendingNotificationRequests().map {
            PendingAlert(id: $0.identifier, fingerprint: $0.content.userInfo[Self.fingerprintKey] as? String ?? "")
        }
    }

    func delivered() async -> [DeliveredAlert] {
        await center.deliveredNotifications().map { DeliveredAlert(requestID: $0.request.identifier, date: $0.date) }
    }

    func removePending(ids: [String]) async {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        // iOS removes them a moment later, one by one, and the free slots are counted right after this.
        // A busy device can need more than a second for a full list.
        let removed = Set(ids)
        for _ in 0..<100 {
            if await !center.pendingNotificationRequests().contains(where: { removed.contains($0.identifier) }) { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func removeDelivered(ids: [String]) async {
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// The Stage 0 test app had the same bundle ID, so its alerts can still be waiting on a test phone.
    func removeTestAppAlerts() async {
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { !$0.hasPrefix(ScheduledRequest.prefix) }
        await removePending(ids: ids)
    }
}

/// Hears about alerts that arrive while Mnesa is open and about alerts that are tapped or cleared.
/// The completion handlers must be called on the main thread. The `async` forms of these methods do not promise that, and UIKit stops the app.
final class AlertReceiver: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let engine: ReminderEngine
    private let respond: @MainActor (SystemNotifications.Action?, UUID?) async -> Void
    init(engine: ReminderEngine, respond: @escaping @MainActor (SystemNotifications.Action?, UUID?) async -> Void) {
        self.engine = engine
        self.respond = respond
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let hasSound = notification.request.content.sound != nil
        Task { @MainActor in
            // Mnesa shows its own banner on time. Behind Control Center or a call it cannot, so iOS does.
            if UIApplication.shared.applicationState == .active { completionHandler(hasSound ? .sound : []) } else { completionHandler([.banner, .list, .sound]) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let alert = DeliveredAlert(requestID: response.notification.request.identifier, date: response.notification.date)
        let action = SystemNotifications.Action(rawValue: response.actionIdentifier)
        Task { @MainActor in
            await engine.confirm(alert)
            await respond(action, ScheduledRequest.reminderID(in: alert.requestID))
            completionHandler()
        }
    }
}
