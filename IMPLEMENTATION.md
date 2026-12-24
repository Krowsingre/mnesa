# Native iPhone implementation

## Scope and state

Build a native SwiftUI iPhone target with a local persistent store, injectable clock and a notification scheduler behind an interface. Keep preview data separate from real user records. No account or server is part of this design. Choose and document the deployment target before selecting storage APIs.

Persist a UUID, created date, title, optional message, icon/tint pair, interval count and unit, optional duration count and unit, activation anchor, absolute end if any, next due date, pause state, frozen interval remainder and schedule revision. Store 24-hour time preference and sort order separately. Use stable request identifiers tied to UUID, revision and occurrence. Serialize updates and reconcile pending requests after launch, foregrounding, authorization changes and failed writes. A stale async completion must never restore a deleted schedule.

## Scheduling contract

- Title required after trimming. The prototype uses 70 characters for title and 300 for message. Default to 30 minutes, no end date, bell and Banner. Intervals and durations are positive whole counts of seconds, minutes, hours, days or weeks. Treat days as 24 elapsed hours. Verify date overflow. The browser has a ten-year validation guard, not a product requirement.
- First occurrence is one interval after activation. For a finite schedule include every occurrence at or before its end. Reject durations shorter than one interval. No end date keeps repeating until paused or deleted. Compute from an anchor and skip missed periods without sending a burst.
- The hero always shows the earliest eligible alert across all reminders regardless of filter or sort. Show All quiet when none qualify. Recompute from dates when returning to the foreground. Use a single visible countdown ticker. Avoid permanent background timers.
- Title, message, icon or style changes preserve the due date and end. Update notification content accordingly. Changing the effective interval or duration restarts timing from Save. Keep paused schedules paused. Cancel discards edits. Preview uses draft text without scheduling or saving it.
- Pause freezes the remaining interval but does not extend a fixed end. Resume with that remainder. If the next occurrence lies beyond the end, show Finishing without further alerts until expiry. Ended reminders can restart for a full new duration. The prototype also restarts ended reminders on Save. Clarify that consequence in native editing before reactivating an expired schedule.
- Delete requires confirmation. Remove only that reminder's future requests, visible alerts and pending callbacks. Identical titles are allowed. Never cancel another reminder by matching its title.
- Filters are All, Active, Paused and Ended. Sort cycles Next up, Name and Newest. The main count is the total. Preferences include 24-hour time and notification history. The web demo keeps 60 session events including labeled previews. Do not misrepresent scheduled events as confirmed delivery.

## Platform constraints to resolve before implementation

Read Apple's [local notification guide](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app), [time interval initializer](https://developer.apple.com/documentation/usernotifications/untimeintervalnotificationtrigger/init(timeinterval:repeats:)) and [authorization guide](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications). Verify behavior on the target SDK and real hardware.

1. Ask for authorization in context. Check current settings. Explain denial and offer system settings. Keep edits available. Never report success if registration failed.
2. For indefinite regular intervals of at least 60 seconds, consider one repeating UNTimeIntervalNotificationTrigger per reminder. Repeating triggers require at least 60 seconds. They also couple the first delay to the repeat interval. Replacing a request after a text edit or pause can shift the first due date. Test this explicitly. Do not silently reset the schedule.
3. For fixed durations use bounded one-shot requests through the inclusive end. A repeating request has no independent stop date. Do not depend on the app waking up to cancel it. Account for the shared pending-request budget across reminders. A finite batch cannot guarantee indefinite sub-minute delivery or a long schedule without replenishment. Background refresh is opportunistic. Surface any coverage gap before saving and obtain a product decision if full coverage is impossible.
4. Foreground Banner disappears after 4.5 seconds. Alert waits for dismissal. Silent records history without an in-app banner. Preview shows all three. Queue simultaneous events, allow dismissal or pausing the source, and avoid duplicate foreground system presentation. Avoid unbounded queues. Background presentation, sound, Focus and banner persistence depend on iOS settings. Never promise a persistent system alert, arbitrary vibration or an exact delivery timestamp. Do not infer silent background execution. Distinguish actual observed events from planned times.
5. Production settings should explain real permission and coverage states in place of browser-only preview help. No sound assets, critical alerts, remote push, accounts or subscriptions are specified.

## Acceptance tests

| Scenario | Expected result |
| --- | --- |
| Start at 09:00, every 15 minutes for one hour | 09:15, 09:30, 09:45, 10:00 only |
| Every 20 minutes for 50 minutes | Two notifications, then Finishing until end |
| Concurrent 15 and 20 minute schedules | Both fire at 60 minutes. Deleting one leaves the other intact |
| Pause at 09:10, resume at 09:25 with five minutes left | Next 09:30 unless already expired. Original end unchanged |
| Change message five minutes before due | Same due date, new content, no duplicate |
| Denied permission, unavailable capacity or failed write | Clear explanation, no false enabled state or lost unrelated requests |
| Relaunch, lock, terminate, reboot, time change, DST | Verify persisted dates, remaining coverage, notification content and no duplicate registration |
| Keyboard, VoiceOver, larger text and narrow phone | Save, cancel, delete, switches and last card remain reachable |

Run node tests/smoke.cjs from the repository root for the browser model smoke test. It uses lightweight DOM stand-ins. Also test actual web controls and native delivery separately. Use an injected clock for native tests. Capture OS version, permission state, pending requests, intended and observed timestamps on a physical iPhone.
