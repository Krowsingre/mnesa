import Foundation

public struct InAppAlert: Equatable, Identifiable, Sendable {
    public let id = UUID()
    /// Nil for previews.
    public var reminderID: UUID?
    public var title: String
    public var message: String
    public var icon: ReminderIcon
    public var style: AlertStyle

    public var isPreview: Bool { reminderID == nil }
    /// Seconds until it closes by itself. Alert waits for the person.
    public var closesAfter: Double? { style.delivery.waitsForDismissal ? nil : 4.5 }

    public init(_ reminder: Reminder) {
        reminderID = reminder.id
        title = reminder.title
        message = reminder.message.isEmpty ? "Time for your reminder." : reminder.message
        icon = reminder.icon
        style = reminder.alert
    }

    public init(previewing draft: ReminderDraft) {
        title = draft.title.trimmed.isEmpty ? "Your reminder" : draft.title.trimmed
        message = draft.message.trimmed.isEmpty ? "This is how your reminder will appear." : draft.message.trimmed
        icon = draft.icon
        style = draft.alert
    }
}

/// Shows one alert at a time and keeps a bounded queue behind it.
public struct InAppAlertQueue: Equatable, Sendable {
    public static let limit = 20
    public private(set) var current: InAppAlert?
    public private(set) var waiting: [InAppAlert] = []

    public init() {}

    public mutating func add(_ alert: InAppAlert) {
        // A reminder that is still waiting to be shown does not need a second place in the queue.
        if let id = alert.reminderID, waiting.contains(where: { $0.reminderID == id }) { return }
        waiting.append(alert)
        if waiting.count > Self.limit { waiting.removeFirst() }
        showNext()
    }

    public mutating func dismiss() {
        current = nil
        showNext()
    }

    public mutating func remove(reminder id: UUID) {
        waiting.removeAll { $0.reminderID == id }
        if current?.reminderID == id { dismiss() }
    }

    private mutating func showNext() {
        if current == nil, !waiting.isEmpty { current = waiting.removeFirst() }
    }
}

extension Sequence where Element == Reminder {
    /// Reminders that came due since the last tick. After a gap only a very recent alert counts, so returning never causes a burst.
    public func due(since last: Date, now: Date, tolerance: TimeInterval = 3) -> [(reminder: Reminder, date: Date)] {
        compactMap { reminder in
            guard let date = reminder.latestOccurrence(after: last, through: now), now.timeIntervalSince(date) < tolerance else { return nil }
            return (reminder, date)
        }.sorted { $0.1 < $1.1 }
    }
}
