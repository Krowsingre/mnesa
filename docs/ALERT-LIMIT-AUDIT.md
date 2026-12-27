# Problem for audit: exact recurring alerts within the iPhone's notification limits

Status: a direction was chosen on 2026-12-25, after two audits and [three experiments](../experiments/lab/RESULTS.md). The rest of this document is the problem as it was written up before that choice.

- **Chosen:** a hybrid engine that picks the method itself, from version 0.3. Any interval in whole minutes, with or without an end or down time. A reminder that is too long to schedule at once is set only after the owner agrees, and is topped up whenever an alert is answered or Mnesa opens. How it works: [ios/README.md](../ios/README.md).
- **Dropped:** the one-hour limit and the whole-hour rule of the unreleased first 0.3.
- **Still a limit:** a long, frequent reminder with an end or down time falls silent if nobody answers an alert or opens Mnesa for long enough. No method on the iPhone alone was found that avoids this. Calendar could for some reminders, with drawbacks, and is not in 0.3.

This document is for a reviewer who has not seen the discussion. It states what Mnesa has to do, what iOS allows and how well each limit is proven, every approach considered so far, and what is still unsolved. It does not recommend an answer.

## The problem in short

Mnesa is an iPhone app for recurring reminders. The owner needs alerts that arrive at exact times, for any interval from 1 minute up, for as long as wanted, with daily down times, and without having to open the app.

An iPhone app cannot run code at a chosen time. It gives iOS notification requests in advance, and iOS delivers them. Three rules of that system conflict with the need:

1. iOS keeps at most 64 waiting requests for the whole app.
2. A request either fires once or repeats forever. It cannot have a start date, an end date or a gap. **Corrected on 27 December 2026: it can end with a week. See the note below.**
3. iOS does not run the app when an alert is delivered, so the app cannot reliably remove or add requests at a given moment.

So a schedule that must stop or pause by itself needs one request for every separate alert, or for every separate time of day. That uses up the 64. A schedule that uses one repeating request cannot stop or pause by itself.

> **Correction, 27 December 2026.** A repeating request that names one week of one year (`yearForWeekOfYear` and `weekOfYear`) with a time of day fires on each day of that week and never again. The simulator (iOS 26) stopped such requests exactly at the end of their week. This was not known when this document was written, and it makes many long reminders with an end possible without opening the app. It has not been checked on an iPhone. See `experiments/lab/RESULTS.md`, part 4.

## What the owner needs

Quotes are the owner's words from 2026-12-25, except where noted.

| # | Need | Source |
| --- | --- | --- |
| 1 | Exact timing | "the exact timing is the entire point of the application" |
| 2 | Reminders with no end date that keep working after the app is forgotten | Audit of the implementation plan, 2026-12-24 |
| 3 | Reminders for a set time, including long ones | "what if i want hourly alerts for a month, or a year" |
| 4 | Down times inside a reminder, with the total duration still counting | "an alert every hour for 36 hours, except for when I'm sleeping" |
| 5 | Any whole-minute interval, including uneven ones | "i would like to be able to have a 7 minute repeating reminder if i want" |
| 6 | One set of rules for all intervals under an hour | "15 to 30 minute reminders should have the same limitations 1 minute reminders do" |
| 7 | Limits that do not look arbitrary | "we need a standardized way to break down available alerts for times under an hour, so the app doesn't seem to set arbitrary limits" |
| 8 | Several reminders at once without crowding each other out | "having all reminders share the same slots appears to cripple the app" |
| 9 | No reminder silently shortened, by its own edit or by another reminder | Audit, 2026-12-24 |
| 10 | No server | "stop asking about a server" |

Settled: the shortest interval is 1 minute, which the owner suggested.

Needs 1 to 9 have not been ranked against each other, apart from the first being called the entire point.

## What iOS allows

VERIFIED means measured in this project on the device named. DOCUMENTED means Apple says so and it was not measured here. UNVERIFIED means neither.

| Rule | Evidence | Status |
| --- | --- | --- |
| At most 64 requests wait per app. A repeating request counts once. | Six fill tests on a physical iPhone (iOS 27.3) and in the simulator. Apple states the number only for its [older notification API](https://developer.apple.com/documentation/uikit/uilocalnotification). | VERIFIED |
| Going over 64 gives no error. iOS silently drops the requests that were registered first. | Same tests. The older documentation says the soonest are kept, which is not what was measured. | VERIFIED |
| A repeating interval must be at least 60 seconds, and the app must remove the request to stop it. | [Apple documentation](https://developer.apple.com/documentation/usernotifications/untimeintervalnotificationtrigger/init(timeinterval:repeats:)) | DOCUMENTED |
| A repeating interval starts when it is registered. Its first alert comes one full interval later. | Same documentation. It has no start or end setting. | DOCUMENTED |
| A repeating clock request fires whenever the clock matches, such as every day at 7:00 or every hour at :15. | iOS calculated the exact dates for 12 intervals from 10 seconds to a week, on the iPhone and in the simulator. | VERIFIED |
| Fixing the year, month and day in a repeating clock request does not create "every hour, but only today". It fires once. | Checked with Swift's date code on Linux, not on an iPhone. | Partly verified |
| Alerts registered in advance arrive on a locked phone. | 60 of 60, 10 seconds apart, for 10 minutes on the iPhone. | VERIFIED |
| Delivery after a force-quit, after a restart and in Low Power Mode | Not tested yet. | UNVERIFIED |
| Whether a repeating interval drifts over days or keeps its rhythm across a restart | Not tested yet. | UNVERIFIED |
| iOS may run an app in the background now and then, at a time iOS chooses. | [Apple documentation](https://developer.apple.com/documentation/backgroundtasks/bgapprefreshtask). It cannot be promised for a given moment. | DOCUMENTED |
| Tapping an alert opens the app. With an extra setting, clearing an alert tells the app too. | [Apple documentation](https://developer.apple.com/documentation/usernotifications/unnotificationcategoryoptions/customdismissaction). Not tested on an iPhone, including when the app was force-quit or many alerts are cleared together. | DOCUMENTED |

Mnesa keeps one of the 64 free as a safety margin, so 63 are usable. In this document one waiting request is called a **slot**.

Focus modes, Silent Mode and the person's notification settings can also hide or mute an alert that iOS delivered on time. That is separate from this problem.

## The four ways to use slots

| Method | Slots | Exact | Never ends | Can stop or skip by itself |
| --- | --- | --- | --- | --- |
| **A. One repeating interval** | 1 | Yes, when started a full interval before the first alert | Yes | No |
| **B. Clock requests**, one for each time in an hour, day or week | One per time | Yes | Yes | Skips down times. Cannot stop at an end date. |
| **C. One-time requests**, one per alert | One per alert | Yes | No | Yes |
| **D. A mix:** repeat first, then switch to one-time requests near the end | 1, then one per remaining alert | Yes | Not needed | Only if the app runs before the end |

B works only for intervals that divide evenly into an hour, a day or a week, and only when the count fits. A 7-minute interval divides into a week but needs 1,440 requests. An 11-minute interval never lines up.

## What this means for real reminders

Down time here is 11 PM to 7 AM every day, which leaves 16 waking hours.

| Reminder | Fewest slots with exact timing | Ends or pauses by itself? |
| --- | --- | --- |
| Hourly, no end | 1 | No end needed |
| Hourly for 36 hours | 36 | Yes |
| Hourly for 36 hours, with down time | About 28, depending on the start | Yes |
| Hourly for a year | 1 | No. The app must run to stop it. |
| Hourly for a year, with down time | 16 | Pauses daily by itself. The app must run to end it. |
| Every 30 minutes, no end, with down time | 32 | Pauses by itself |
| Every 15 minutes, no end, with down time | 64 | Does not fit |
| Every 10 minutes for 36 hours | 216, or 1 if it does not have to stop by itself | Not within the limit |
| Every minute, no end | 1 | No end needed |
| Every minute for an hour | 60, or 1 if it does not have to stop by itself | Yes, but it uses nearly everything |
| Every minute, no end, with down time | 960 | Does not fit |
| Every 7 minutes, no end, started fresh | 1 | No end needed |
| Every 7 minutes, no end, resumed with 3 minutes left | No exact method fits | Either the interval starts over, or alerts are set only up to a date |
| Every 7 minutes, no end, with down time | 960 a week | Does not fit |

All reminders in the app share the 63 slots.

## What was considered, and the response

In order. "Built" means code exists; it does not mean approved.

| # | Approach | What it gives | What it costs | Response |
| --- | --- | --- | --- | --- |
| 1 | Ask when exact timing and no end date conflict: start the interval over, or keep the timing and set alerts only up to a date | Nothing is shortened silently | A question many people will not understand. The second choice depends on opening the app. | Required by the audit and in version 0.2. The owner then met it and asked "what does this message mean?" |
| 2 | An online server that sends alerts beyond what the phone holds | No 64 limit, exact ends and down times | Needs a connection and hosting, stores reminder text off the phone, and Apple does not guarantee delivery | Declined |
| 3 | A 1-minute minimum | Every interval can use method A | No shorter reminders | Suggested by the owner. Accepted. |
| 4 | The owner's model: each stretch between down times is one alert with a start and an end, so 36 hours with down times is 2 or 3 alerts | Few slots, easy to understand | iOS has no repeating request with a start or an end, so it cannot be registered that way | Not possible with these requests. It remains the clearest description of what the owner expects. |
| 5 | One daily request for each waking hour (method B) | Hourly reminders with down time run forever in 16 slots | Only whole hours that divide a day (1, 2, 3, 4, 6, 8, 12, 24). 16 slots each, so three such reminders use 48. The app must run to end them. | "your solution for hourly alerts is approved." The later objection to shared slots also touches this. |
| 6 | Repeat first, stop when the app runs (method D) | Long reminders with an end date use few slots | If nobody opens the app or touches an alert, and iOS does not run it, alerts go on past the end | Built for long reminders. Explained, not approved on its own. |
| 7 | Add alerts to the iPhone's calendar | Calendar events can repeat daily and end on a date, outside the 64 | Alerts come from Calendar, without Mnesa's look, styles or history. 16 events every day for an hourly reminder. They may appear on other devices. | The owner raised it as a question. The advice was to leave it out. Not decided. |
| 8 | Read the calendar to skip alerts during events | Down times that follow appointments | Changes are noticed only when the app runs. Single gaps break method B. | Same as 7 |
| 9 | Reminders under an hour run in blocks of up to one hour, one slot per alert | Each block ends exactly by itself | Every minute uses 60 slots, so little else fits beside it. No reminder under an hour can run longer without being started again. | First described by the owner ("minute alerts can only be scheduled in one hour blocks at a time"). Built, then rejected with the other options. |
| 10 | Allow only intervals that divide into 60, and show "Uses 12 slots, 40 free" | One rule, and a visible limit | No 7-minute reminder. Exposes a technical limit. | Declined |
| 11 | One repeating request for every reminder under an hour, any length | 1 slot each, any interval, dozens of reminders | Does not stop by itself. A 1-minute reminder that ends during sleep could continue all night. No down time. | Declined |
| 12 | As 11, but reminders with 12 or fewer alerts use one slot per alert | Short ones end by themselves | Longer ones still do not. Two behaviors to explain. | Declined with 11 |

The owner's conclusion: "i don't like any of these solutions."

### Statements that were wrong or changed

The explanations shifted during the discussion, which made it harder to follow. These are the corrected versions:

- The usable total is 63 slots, not 64.
- A reminder with an end date does not always need one slot per alert. It can repeat, if it is acceptable that the app must run to stop it.
- Keeping "no end date" does not change the interval. It only starts the count over from the moment of saving or resuming.
- "Limit minute alerts to hour intervals" was first read as "all alerts must be hourly", then as "down time needs whole hours". The owner meant one-hour blocks.
- An hourly reminder that is resumed partway through needs 1 slot, not up to 24. Every hour at the same minute is a single clock request.

## The open problem

Within iOS local notifications, these cannot all be true at once:

- exact timing
- any interval from 1 minute up
- any length, or no end
- ends and down times that work without anyone touching the phone
- several reminders at the same time

This follows from the rules above. Stopping or pausing without the app running needs one slot per remaining alert or per time of day, and all reminders share 63. Moving slots around does not remove the conflict. A solution has to do at least one of these: give something up in a way the owner accepts, use another iOS feature, or find a mistake in the rules above.

### Not examined far enough

These were not worked through with the owner. They are leads, not suggestions, and nothing here has been tested.

| Lead | What is known | What is unknown |
| --- | --- | --- |
| [AlarmKit](https://developer.apple.com/documentation/alarmkit/scheduling-an-alarm-with-alarmkit) (iOS 26 and later) | A separate system for alarms and timers that also sounds in Silent Mode and Focus. Repeats weekly on chosen days. Apple states [no fixed maximum](https://developer.apple.com/forums/thread/797158), but the phone may refuse more. An Apple reply says an alarm [rings until someone stops it](https://developer.apple.com/forums/thread/852856), and that many alarms in a row are not what it was designed for. Developers report [late or missing alarms](https://developer.apple.com/forums/thread/825427) in dense schedules. | How many alarms fit in practice. Whether its full alarm screen suits a gentle reminder. It would replace the approved alert design and raise the minimum from iOS 17 to 26. |
| Screen Time schedules ([DeviceActivity](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter)) | Can run a small part of an app when a scheduled period starts or ends, but Apple says only when the device is in use. | Whether Apple would allow this use, what permission it needs, and whether that code can change waiting notifications in time |
| Calendar events (row 7) | [Recurrence rules](https://developer.apple.com/documentation/eventkit/ekrecurrencerule) can end on a date or after a number of times. | Limits on the number of events and alerts, delivery timing, and how it would look and feel |
| A Shortcuts automation set up by the person | Can run at a time of day. An app cannot create it. | Whether it could top up Mnesa's slots each day without being noticed, including on a locked phone |
| Refilling whenever the app gets a chance: opened, alert tapped or cleared, background refresh | Partly built. Each chance adds the next alerts. | How often it happens in daily use, and so how long a dense reminder survives untouched |

## Questions for the reviewer

1. Is any rule under "What iOS allows" wrong, incomplete or out of date for iOS 27?
2. Is there an iOS feature, or a way of combining requests, that this document missed?
3. If the conflict is real, which need should give way, for which reminders, and how should the app say so?
4. Which is worse for a reminder nobody is attending to: alerts that continue past their end, or alerts that stop early?
5. Should every reminder follow one rule, or is it acceptable for short, long, frequent and hourly reminders to behave differently?
6. How should limited room be explained without talking about slots?
7. What has to be measured on an iPhone before a solution is accepted?

A proposed solution should state, for every row in "What this means for real reminders", how many slots it uses, whether the timing is exact, what happens at the end and in down times if nobody touches the phone, and what the person sees when it does not fit.

## State of the code

- Version 0.2 is on `main` and on TestFlight. It uses methods A, B (up to 12 slots) and C, and asks the question in row 1.
- Rows 3, 5, 6 and 9 were built on a branch as a first version 0.3, which was never released. The hybrid engine replaced it.
- The scheduling rules are in `ios/MnesaCore/Sources/MnesaCore/SchedulePlanner.swift`. `ReminderEngine.swift` beside it registers alerts, checks what iOS holds and restores the old schedule if a change fails.
- The limit tests are in `experiments/stage0`.
- Three other changes are wanted whatever is decided here: hiding the keyboard at any time in the editor, Preview and Save side by side at the bottom, and down time for hourly reminders.
