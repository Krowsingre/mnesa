import XCTest

/// The real app, its real storage and its real controls.
final class MnesaUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launch()
    }

    private func screenshot(_ name: String) {
        Thread.sleep(forTimeInterval: 1) // Past the 220 ms entrance.
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCreateEditPauseRelaunchAndDelete() {
        app.buttons["New reminder"].tap()
        screenshot("editor")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Enter a reminder title."].waitForExistence(timeout: 3))

        let title = app.textFields["Reminder"]
        title.tap()
        title.typeText("Tea")
        screenshot("keyboard")
        XCTAssertTrue(app.buttons["Save"].isHittable)
        app.buttons["Save"].tap()

        allowNotifications()
        let card = app.buttons["Tea"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue((card.value as? String ?? "").contains("Every 30 minutes, No end, Banner, Next:"), "\(card.value ?? "")")
        screenshot("home")

        app.switches["Tea"].tap()
        expect(card, contains: "Paused")
        app.terminate()
        app.launch()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        expect(card, contains: "Paused")
        app.switches["Tea"].tap()
        expect(card, contains: "Next:")

        card.tap()
        XCTAssertTrue(app.staticTexts["Your existing schedule will be preserved."].waitForExistence(timeout: 3))
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        XCTAssertTrue(app.staticTexts["“Tea” and its future alerts will be removed."].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Edit reminder"].waitForExistence(timeout: 3))
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        app.buttons["Delete reminder"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    }

    func testAnAlertAppearsWhileTheAppIsOpen() {
        app.buttons["New reminder"].tap()
        let title = app.textFields["Reminder"]
        title.tap()
        title.typeText("Soon")
        let count = app.textFields["Repeat every"]
        count.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        count.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "8")
        app.buttons["Repeat every unit"].tap()
        app.buttons["Seconds"].tap()
        XCTAssertEqual(count.value as? String, "8")
        screenshot("seconds")
        app.buttons["Save"].tap()
        allowNotifications()
        XCTAssertTrue(app.buttons["Soon"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause reminder"].waitForExistence(timeout: 12))
        screenshot("banner")
        app.buttons["Pause reminder"].tap()
        XCTAssertTrue(app.buttons["Pause reminder"].waitForNonExistence(timeout: 3))
        expect(app.buttons["Soon"], contains: "Paused")
        app.buttons["Soon"].tap()
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        app.buttons["Delete reminder"].tap()
    }

    /// The real thing: iOS delivers while Mnesa is in the background, and a tap opens Mnesa and confirms the delivery.
    func testIOSDeliversWhileMnesaIsInTheBackground() {
        app.buttons["New reminder"].tap()
        let title = app.textFields["Reminder"]
        title.tap()
        title.typeText("Kettle")
        let count = app.textFields["Repeat every"]
        count.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        count.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "15")
        app.buttons["Repeat every unit"].tap()
        app.buttons["Seconds"].tap()
        app.buttons["Save"].tap()
        allowNotifications()
        let card = app.buttons["Kettle"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))

        XCUIDevice.shared.press(.home)
        let alert = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Kettle'")).firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 40), springboard.debugDescription)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "delivered"
        picture.lifetime = .keepAlways
        add(picture)
        alert.tap()

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        app.switches["Kettle"].tap()
        expect(card, contains: "Paused")
        app.buttons["Settings"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Notification history'")).firstMatch.tap()
        let confirmed = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Kettle' AND NOT label CONTAINS 'Scheduled'")).firstMatch
        XCTAssertTrue(confirmed.waitForExistence(timeout: 5), app.debugDescription)
        screenshot("history")
        app.buttons["Done"].tap()
        card.tap()
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        app.buttons["Delete reminder"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    }

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Only the first save of a fresh installation asks.
    private func allowNotifications() {
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
    }

    private func expect(_ element: XCUIElement, contains text: String) {
        let matches = NSPredicate { object, _ in ((object as? XCUIElement)?.value as? String ?? "").contains(text) }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: matches, evaluatedWith: element)], timeout: 5), .completed, "\(element.value ?? "")")
    }
}
