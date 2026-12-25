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

iOS keeps 64 waiting notifications per app and silently drops the ones registered first beyond that, so Mnesa plans for at most 60, or 63 beside an hour of minute alerts.

The shortest interval is 1 minute. Minute intervals run for up to 1 hour at a time and are always set one alert at a time, so they end by themselves. A request is a rule, so one repeating request can fire any number of times.

1. The next alert is one full interval away: one repeating request.
2. The interval divides an hour, day or week: repeating clock requests, as many as fit.
3. Down time, only for 1, 2, 3, 4, 6, 8, 12 or 24 hours: one daily request for each time of day outside the down time. Nothing is set for the other hours, and a duration keeps running through them.
4. Otherwise: one request per alert. Without enough room for all of them Mnesa asks first and shows the date.

iOS cannot end a repeating request by itself. A reminder with an end and more than 48 alerts to go starts as a repeating one (`Coverage.untilStopped`). When Mnesa runs with 48 or fewer left, it replaces that with one request per alert, which ends exactly. Mnesa runs when it is opened, when an alert is tapped or cleared, and when iOS grants a background refresh. If none of these happens before the end, alerts go on until one does.

Every change is saved, registered, read back from iOS and only then confirmed. If a step fails, the old schedule stays.

## Not yet verified on an iPhone

Delivery after force-quitting, in Low Power Mode and after a restart, stopping a long reminder on time, a clock change by hand, and battery use. The app icon is a development icon.
