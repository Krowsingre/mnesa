# Mnesa for iPhone

SwiftUI, iOS 17 or later, no third-party code. The approved design is in the repository root and stays the reference.

| Folder | Contents |
| --- | --- |
| `MnesaCore` | Dates, scheduling, storage and history. No interface, so its tests run anywhere Swift does. |
| `App` | The screens, and `SystemNotifications.swift`, the only code that talks to iOS notifications. |
| `ParityTests` | Draws the unchanged prototype and the app at three sizes with the clock at 9:41, and tests the engine with the simulator's real Notification Center. |
| `UITests` | Taps through the real app, including an alert that iOS delivers in the background. |

## Build and test

```sh
swift test --package-path ios/MnesaCore
xcodebuild test -project ios/Mnesa.xcodeproj -scheme Mnesa -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max'
```

`.github/workflows/ios.yml` runs the engine and tap-through tests on every change. Put `[compare]` in the commit message to compare with the prototype as well. Raise the number in `ios/TESTFLIGHT` to upload a build with `.github/workflows/testflight.yml`.

## How scheduling works

iOS keeps 64 waiting notifications per app and silently drops the ones registered first beyond that, so Mnesa uses at most 63. The person never sees this number or picks a method. Any interval from 1 minute, any duration and any down time can be combined.

A request is a rule, so one repeating request can fire any number of times. `SchedulePlanner` takes the first method that is exact:

1. No end, no down time: one repeating request, or a few repeating clock requests when the next alert is not a full interval away.
2. No end, with down time, and the interval divides a day: one daily request on the phone's own clock for each time outside the down time. A clock change cannot move these into the down time. The reminder's own dates follow when Mnesa next runs. Alerts set one by one for a reminder with down time also keep their time on the phone's clock on a journey. When Mnesa next runs, it sets them again with the exact interval and end.
3. With an end: one request per alert, when all of them fit.
4. Anything else is an extended reminder, and Mnesa asks first. The next alerts are set one by one, and `ReminderEngine.shareRoom` adds more each time Mnesa runs: when it is opened, when an alert is tapped, cleared or answered with Okay, Pause or Stop, and when iOS grants a background refresh. If none of these happens in time, the alerts stop until one does.

Extended reminders are promised half of the room and use all of it. When another reminder needs room, they give back only what was not promised. The date shown is always the promised one.

Every change is saved, registered, read back from iOS and only then confirmed. If a step fails, the old schedule is put back and checked. If that fails too, Mnesa says so and tries again at every check.

## Not yet verified on an iPhone

Delivery after force-quitting, in Low Power Mode and after a restart, the alert buttons and clearing with Mnesa closed, a clock change by hand, and battery use. The app icon is a development icon.
