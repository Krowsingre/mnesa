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

    private func startAlerts() {
        app.launchArguments = ["-alerts"]
        app.launch()
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 20) { allow.tap() }
        let set = app.staticTexts["alerts set"]
        XCTAssertTrue(set.waitForExistence(timeout: 60))
        app.launchArguments = []
    }

    /// Prints the log without setting anything.
    private func printLog(_ name: String) {
        app.launchArguments = []
        app.activate()
        app.buttons["Show log"].tap()
        XCTAssertTrue(app.staticTexts["log"].waitForExistence(timeout: 20))
        print("LAB \(name) log:\n\(app.staticTexts["log"].label)\nLAB end")
    }

    private var alert: XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lab alert'")).firstMatch
    }

    private func act(_ button: String, terminated: Bool) {
        startAlerts()
        if terminated { app.terminate() } else { XCUIDevice.shared.press(.home) }
        XCTAssertTrue(alert.waitForExistence(timeout: 40), springboard.debugDescription)
        alert.press(forDuration: 1.5)
        shot("expanded")
        let action = springboard.buttons[button]
        XCTAssertTrue(action.waitForExistence(timeout: 10), springboard.debugDescription)
        action.tap()
        sleep(6)
        printLog("\(button), terminated \(terminated)")
    }

    func testDoneInBackground() { act("Done", terminated: false) }
    func testDoneWhenTerminated() { act("Done", terminated: true) }

    /// Opens Notification Center and clears one alert.
    func testClear() {
        startAlerts()
        app.terminate()
        XCTAssertTrue(alert.waitForExistence(timeout: 40))
        sleep(35)
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.0))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.8)))
        sleep(3)
        shot("notification center")
        print("LAB center: " + springboard.debugDescription)
        let cell = alert
        XCTAssertTrue(cell.exists)
        cell.swipeLeft()
        sleep(2)
        shot("swiped")
        let clear = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Clear'")).firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 5), springboard.debugDescription)
        print("LAB clear button: \(clear.label)")
        clear.tap()
        sleep(6)
        XCUIDevice.shared.press(.home)
        printLog("Clear, terminated true")
    }

    func testCalendar() {
        app.launchArguments = ["-calendar"]
        app.launch()
        let done = app.staticTexts["calendar done"]
        XCTAssertTrue(done.waitForExistence(timeout: 240))
        printLog("calendar")
        XCUIDevice.shared.press(.home)
        // Banners stay for a few seconds only, so this watches for each one.
        var seen: [String] = []
        let end = Date().addingTimeInterval(8.5 * 60)
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lab series' OR label CONTAINS 'Lab many'")).firstMatch
        var last = Date.distantPast
        while Date() < end {
            if banner.exists, Date().timeIntervalSince(last) > 20 {
                last = Date()
                seen.append("\(Date().timeIntervalSince1970) \(banner.label)")
                shot("calendar banner")
            }
            usleep(500_000)
        }
        print("LAB calendar banners: \(seen)")
        XCTAssertFalse(seen.isEmpty, springboard.debugDescription)
    }
}
