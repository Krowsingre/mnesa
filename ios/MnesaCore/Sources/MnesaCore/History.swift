import Foundation

public struct HistoryEvent: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Delivery was seen in Notification Center.
        case observed
        /// Shown inside Mnesa.
        case presented
        /// The person tapped Preview notification.
        case preview
        /// iOS had it registered, but delivery could not be confirmed.
        case unconfirmed
        /// It could not be registered.
        case failed

        /// The small suffix in the history list. Confirmed alerts need none.
        public var label: String? {
            switch self {
            case .observed, .presented: nil
            case .preview: "Preview"
            case .unconfirmed: "Scheduled"
            case .failed: "Not scheduled"
            }
        }
    }

    public var id = UUID()
    /// Nil for previews.
    public var reminderID: UUID?
    public var title: String
    public var message: String
    public var alert: AlertStyle
    public var date: Date
    public var state: State

    public init(reminderID: UUID?, title: String, message: String, alert: AlertStyle, date: Date, state: State) {
        self.reminderID = reminderID
        self.title = title
        self.message = message
        self.alert = alert
        self.date = date
        self.state = state
    }

    public init(_ reminder: Reminder, date: Date, state: State) {
        self.init(reminderID: reminder.id, title: reminder.title, message: reminder.message, alert: reminder.alert, date: date, state: state)
    }
}

public struct HistoryLog: Codable, Equatable, Sendable {
    public static let limit = 60
    /// Newest first.
    public private(set) var events: [HistoryEvent] = []

    /// Nothing up to this moment is listed again, although Notification Center may still show it.
    private var clearedAt: Date?

    public init() {}

    public mutating func clear(at now: Date) {
        events = []
        clearedAt = now
    }

    /// One entry per alert: a confirmed state replaces an unconfirmed one, never the other way round.
    public mutating func add(_ event: HistoryEvent) {
        if let clearedAt, event.date <= clearedAt { return }
        if let id = event.reminderID, let index = events.firstIndex(where: {
            $0.reminderID == id && abs($0.date.timeIntervalSince(event.date)) < 1
        }) {
            if events[index].state == .unconfirmed { events[index].state = event.state }
            return
        }
        let index = events.firstIndex { $0.date <= event.date } ?? events.count
        events.insert(event, at: index)
        if events.count > Self.limit { events.removeLast(events.count - Self.limit) }
    }

    /// Adds the alerts iOS had registered between two checks. Nothing beyond the real coverage is listed.
    public mutating func addRegistered(_ plan: SchedulePlan, after earlier: Date, through now: Date, delivered: [DeliveredAlert]) {
        guard !plan.requests.isEmpty else { return }
        var limit = now
        if case .limited = plan.coverage { limit = min(now, plan.requests.map(\.fireDate).max()!) }
        guard var date = plan.reminder.latestOccurrence(after: earlier, through: limit) else { return }
        let ids = Set(plan.requests.map(\.id))
        let seen = delivered.filter { ids.contains($0.requestID) }.map(\.date)
        for _ in 0..<Self.limit where date > earlier {
            let observed = seen.contains { abs($0.timeIntervalSince(date)) < plan.reminder.deliverySlack }
            add(HistoryEvent(plan.reminder, date: date, state: observed ? .observed : .unconfirmed))
            guard let previous = plan.reminder.latestOccurrence(after: earlier, through: date.addingTimeInterval(-0.5)),
                  previous > plan.reminder.activatedAt else { break }
            date = previous
        }
    }
}
