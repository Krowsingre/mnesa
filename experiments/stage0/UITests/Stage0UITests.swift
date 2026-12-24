import XCTest

final class Stage0UITests: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }

    private func waitFor(_ s: String, _ timeout: TimeInterval) {
        let p = NSPredicate(format: "label == %@", s)
        let e = expectation(for: p, evaluatedWith: app.staticTexts["status"])
        wait(for: [e], timeout: timeout)
    }
    private func start(_ button: String) {
        app.launch(); app.buttons[button].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        // The prompt can take a while on a freshly booted simulator; it never shows once answered.
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if app.staticTexts["authorized"].exists { return }
            if allow.waitForExistence(timeout: 2) { allow.tap() }
        }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTFail("No permission. Buttons on screen: " + springboard.buttons.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
    }

    func test1Capacity() { start("Capacity"); waitFor("done", 420) }
    func test2Fonts() { app.launch(); app.buttons["Fonts"].tap(); waitFor("fonts done", 180) }
    func test3Foreground() { start("Deliver"); waitFor("delivering", 90); sleep(130) }
    func test4Background() {
        start("Deliver"); waitFor("delivering", 90)
        XCUIDevice.shared.press(.home); sleep(130)
        app.activate(); app.buttons["Collect"].tap(); waitFor("collected", 60)
    }
    func test5Terminated() {
        start("Deliver"); waitFor("delivering", 90); app.terminate(); sleep(130)
        app.launchArguments = ["-collectOnLaunch"]; app.launch(); waitFor("collected", 60)
    }
}
