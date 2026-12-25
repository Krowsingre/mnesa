import Foundation
import MnesaCore
import SwiftUI
@testable import Mnesa

/// The prototype's four records, for comparison only. They are never part of the app.
enum Samples {
    /// 09:41 on 24 December 2026, local time.
    static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9, minute: 41))!

    static func reminder(_ index: Int, _ title: String, _ message: String, _ interval: Span, in minutes: Double, _ icon: ReminderIcon,
                         for hours: Int? = nil, _ alert: AlertStyle, paused: Bool = false) -> Reminder {
        var draft = ReminderDraft()
        draft.allowsOldTiming = true
        draft.title = title; draft.message = message; draft.icon = icon; draft.alert = alert
        draft.intervalCount = interval.count; draft.intervalUnit = interval.unit
        if let hours { draft.hasDuration = true; draft.durationCount = hours }
        var result = try! draft.reminder(editing: nil, now: now)
        result.createdAt = now.addingTimeInterval(Double(index) / 1000)
        result.nextDue = now.addingTimeInterval(minutes * 60)
        if paused { result.isPaused = true; result.pausedRemaining = Int(minutes * 60) }
        return result
    }

    static var all: [Reminder] {
        [reminder(1, "Drink water", "Take a moment to hydrate.", Span(30, .minutes), in: 14.5, .water, .banner),
         reminder(2, "Stand & stretch", "Get up and move around for a minute.", Span(1, .hours), in: 32, .move, for: 6, .alert),
         reminder(3, "Rest your eyes", "Look away from your screen for 20 seconds.", Span(20, .minutes), in: 17, .eye, for: 4, .banner),
         reminder(4, "Read a chapter", "Pick up where you left off.", Span(1, .days), in: 180, .book, .silent, paused: true)]
    }
}
