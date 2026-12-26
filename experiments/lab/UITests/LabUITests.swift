import XCTest

final class LabUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// The app writes what happens to its own log, which the workflow prints. Nothing here opens the app again,
    /// because that would hide whether iOS had started it.
    private func startAlerts(quit: Bool = false) {
        app.launchArguments = quit ? ["-alerts", "-quit"] : ["-alerts"]
        app.launch()
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 20) { allow.tap() }
        let set = app.staticTexts["alerts set"]
        XCTAssertTrue(set.waitForExistence(timeout: 60))
    }

    private var alert: XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lab alert'")).firstMatch
    }

    private func act(_ button: String) {
        XCTAssertTrue(alert.waitForExistence(timeout: 40))
        alert.press(forDuration: 1.5)
        shot("expanded")
        let action = springboard.buttons[button]
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        action.tap()
        sleep(30)
    }

    func testDoneInBackground() {
        startAlerts()
        XCUIDevice.shared.press(.home)
        act("Done")
    }

    func testDoneWhenClosed() {
        startAlerts(quit: true)
        XCUIDevice.shared.press(.home)
        act("Done")
    }

    /// Opens Notification Center and clears the alerts there.
    func testClear() {
        startAlerts()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(alert.waitForExistence(timeout: 40))
        // A banner would catch the swipe.
        XCTAssertTrue(alert.waitForNonExistence(timeout: 20))
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.001))
        top.press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)))
        sleep(2)
        shot("notification center")
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.swipeLeft()
        sleep(1)
        shot("swiped")
        let clear = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear'")).firstMatch
        if clear.waitForExistence(timeout: 5) { clear.tap() }
        sleep(10)
        shot("cleared")
    }

    /// Alerts that repeat inside one week only. The app stays open across the end of that week and logs each arrival.
    func testWeeks() {
        app.launchArguments = ["-weeks"]
        app.launch()
        XCTAssertTrue(app.staticTexts["weeks set"].waitForExistence(timeout: 90))
        sleep(9 * 60)
        app.terminate()
        app.launchArguments = ["-days"]
        app.launch()
        XCTAssertTrue(app.staticTexts["days set"].waitForExistence(timeout: 90))
    }

    /// Eight alerts a minute apart. Each banner is swiped away, because one that stays can hide the next.
    func testCalendar() {
        app.launchArguments = ["-calendar", "-delivery"]
        app.launch()
        XCTAssertTrue(app.staticTexts["calendar done"].waitForExistence(timeout: 240))
        // Calendar asks for its own permissions the first time.
        let calendar = XCUIApplication(bundleIdentifier: "com.apple.mobilecal")
        calendar.launch()
        for _ in 0..<3 {
            for name in ["Continue", "Allow", "Allow While Using App", "Not Now"] {
                for place in [calendar, springboard] where place.buttons[name].exists { place.buttons[name].tap() }
            }
            sleep(1)
        }
        XCUIDevice.shared.press(.home)
        print("LAB watching from \(Date())")
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lab series' OR label CONTAINS 'Lab many'")).firstMatch
        let end = Date().addingTimeInterval(12 * 60)
        var seen = 0, checks = 0
        while Date() < end, seen < 8 {
            checks += 1
            if banner.exists {
                seen += 1
                print("LAB banner \(Date()) \(banner.label)")
                banner.swipeUp()
                _ = banner.waitForNonExistence(timeout: 5)
            }
            usleep(300_000)
        }
        print("LAB stopped at \(Date()) after \(checks) checks")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.001))
            .press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)))
        sleep(2)
        shot("notification center")
        let all = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lab '"))
        for index in 0..<min(all.count, 20) { print("LAB center \(all.element(boundBy: index).label)") }
    }
}
