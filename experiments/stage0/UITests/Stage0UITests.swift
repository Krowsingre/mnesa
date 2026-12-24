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
        if allow.waitForExistence(timeout: 5) { allow.tap() }
    }

    func test1Capacity() { start("Capacity"); waitFor("done", 240) }
    func test2Fonts() { app.launch(); app.buttons["Fonts"].tap(); waitFor("fonts done", 60) }
    func test3Foreground() { start("Deliver"); waitFor("delivering", 30); sleep(130) }
    func test4Background() {
        start("Deliver"); waitFor("delivering", 30)
        XCUIDevice.shared.press(.home); sleep(130)
        app.activate(); app.buttons["Collect"].tap(); waitFor("collected", 20)
    }
    func test5Terminated() {
        start("Deliver"); waitFor("delivering", 30); app.terminate(); sleep(130)
        app.launchArguments = ["-collectOnLaunch"]; app.launch(); waitFor("collected", 20)
    }
}
