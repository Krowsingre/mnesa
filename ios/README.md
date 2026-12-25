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

iOS keeps 64 waiting notifications per app and silently drops the ones registered first beyond that, so Mnesa plans for at most 60.

1. No end date and the next alert is one full interval away: one repeating request.
2. No end date and the interval divides a minute, hour, day or week: up to 12 repeating clock requests.
3. Otherwise: one request per alert. Without an end date this has to stop somewhere, so Mnesa asks first and shows the date.

Every change is saved, registered, read back from iOS and only then confirmed. If a step fails, the old schedule stays.

## Not yet verified on an iPhone

Delivery after force-quitting, in Low Power Mode and after a restart, intervals under a minute over a long time, a clock change by hand, and battery use. The app icon is a development icon.
