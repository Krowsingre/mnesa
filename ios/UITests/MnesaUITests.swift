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
        app.buttons["Every day"].tap()
        XCTAssertTrue(app.staticTexts["No alerts from 11:00 PM to 7:00 AM, every day."].waitForExistence(timeout: 10))
        screenshot("down time")
        app.buttons["None"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Enter a reminder title."].waitForExistence(timeout: 10))

        let title = app.textFields["Reminder"]
        type("Tea", into: title)
        screenshot("keyboard")
        hideKeyboard()
        XCTAssertTrue(app.buttons["Preview"].isHittable)
        XCTAssertTrue(app.buttons["Save"].isHittable)
        app.buttons["Save"].tap()

        allowNotifications()
        let card = app.buttons["Tea"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue((card.value as? String ?? "").contains("Every hour, No end, Banner, Next:"), "\(card.value ?? "")")
        screenshot("home")

        app.switches["Tea"].tap()
        expect(card, contains: "Paused")
        app.terminate()
        app.launch()
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        expect(card, contains: "Paused")
        app.switches["Tea"].tap()
        expect(card, contains: "Next:")

        card.tap()
        XCTAssertTrue(app.staticTexts["Your existing schedule will be preserved."].waitForExistence(timeout: 10))
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        XCTAssertTrue(app.staticTexts["“Tea” and its future alerts will be removed."].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Edit reminder"].waitForExistence(timeout: 10))
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        app.buttons["Delete reminder"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 15))
    }

    func testASwipeDownClosesASheet() {
        app.buttons["New reminder"].tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        func pull(from element: XCUIElement, by distance: CGFloat) {
            let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .default, thenHoldForDuration: 0.3)
        }
        /// Pulls on the middle of the row that holds the element, which is the sheet's heading.
        func pull(rowOf element: XCUIElement, by distance: CGFloat) {
            let frame = element.frame
            print("CHECK pulling at \(frame.midY), texts named New reminder: \(app.staticTexts.matching(identifier: "New reminder").count)")
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width / 2, dy: frame.midY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .default, thenHoldForDuration: 0.3)
        }
        // A short pull lets go of nothing, and the button under the finger is not pressed.
        pull(from: app.buttons["Heart icon"], by: 60)
        sleep(1)
        XCTAssertTrue(cancel.isHittable)
        XCTAssertFalse(app.buttons["Heart icon"].isSelected)
        pull(from: app.buttons["None"], by: 100)
        sleep(1)
        XCTAssertTrue(cancel.isHittable, "A pull of 100 points closed the sheet")
        // Further down the content, the same movement scrolls.
        app.buttons["For a duration"].tap()
        app.buttons["Every day"].tap()
        app.swipeUp()
        screenshot("scrolled")
        let style = app.buttons["Banner"], before = style.frame.minY
        pull(from: style, by: 60)
        sleep(1)
        screenshot("scrolled back")
        XCTAssertTrue(app.buttons["Save"].exists)
        XCTAssertGreaterThan(style.frame.minY, before + 20, "The content did not scroll")
        // While typing, it puts the keyboard away first.
        for _ in 0..<3 where !cancel.isHittable { pull(from: app, by: 150) }
        type("Tea", into: app.textFields["Reminder"])
        pull(rowOf: cancel, by: 300)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
        XCTAssertTrue(cancel.exists)
        screenshot("before the swipe")
        pull(rowOf: cancel, by: 300)
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
        screenshot("after the swipe")
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10))
        pull(rowOf: app.buttons["Done"], by: 250)
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 10))
    }

    func testTheLookCanBeChosen() {
        /// The middle of the screen's left edge, which shows only the background.
        func brightness() -> CGFloat {
            let image = XCUIScreen.main.screenshot().image.cgImage!
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: -4, y: -image.height / 2, width: image.width, height: image.height))
            return CGFloat(pixel[0]) / 255
        }
        /// A slow machine needs a while to change its look.
        func expect(light: Bool, _ step: String) {
            let start = Date()
            var isLight = !light
            while isLight != light, Date().timeIntervalSince(start) < 30 { sleep(1); isLight = brightness() > 0.5 }
            print("CHECK \(step): \(isLight ? "light" : "dark") after \(Int(Date().timeIntervalSince(start))) s, the device is set to \(XCUIDevice.shared.appearance.rawValue)")
            if isLight != light { screenshot("wrong look, \(step)") }
            XCTAssertEqual(isLight, light, step)
        }
        func choose(_ look: String) {
            app.buttons["Settings"].tap()
            XCTAssertTrue(app.buttons[look].waitForExistence(timeout: 10))
            app.buttons[look].tap()
            screenshot("settings \(look)")
            app.buttons["Done"].tap()
            XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 10))
        }
        // The build machine sets the simulator to dark before the tests.
        print("CHECK the test itself sees \(UIScreen.main.traitCollection.userInterfaceStyle.rawValue), the device is set to \(XCUIDevice.shared.appearance.rawValue)")
        expect(light: false, "System on a dark iPhone")
        choose("Light")
        expect(light: true, "Light chosen")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 15))
        expect(light: true, "Light after a restart")
        choose("System")
        expect(light: false, "System chosen")
        choose("Dark")
        expect(light: false, "Dark chosen")
        choose("System")
        XCUIDevice.shared.appearance = .light
        defer { XCUIDevice.shared.appearance = .dark }
        sleep(5)
        print("CHECK the test itself sees \(UIScreen.main.traitCollection.userInterfaceStyle.rawValue) after the change")
        XCUIDevice.shared.press(.home)
        screenshot("Home Screen after the change")
        app.activate()
        expect(light: true, "the iPhone turned light")
    }

    func testAnAlertAppearsWhileTheAppIsOpen() {
        app.buttons["New reminder"].tap()
        let title = app.textFields["Reminder"]
        type("Soon", into: title)
        repeatEveryMinute()
        screenshot("number")
        app.buttons["Save"].tap()
        allowNotifications()
        XCTAssertTrue(app.buttons["Soon"].waitForExistence(timeout: 15))
        let pause = app.buttons["Pause reminder"]
        XCTAssertTrue(pause.waitForExistence(timeout: 90))
        screenshot("banner")
        // The banner closes by itself after a few seconds, and a slow machine needs that long for the picture. The next alert gets the tap.
        XCTAssertTrue(pause.waitForNonExistence(timeout: 30))
        XCTAssertTrue(pause.waitForExistence(timeout: 90))
        pause.tap()
        expect(app.buttons["Soon"], contains: "Paused")
        XCTAssertTrue(pause.waitForNonExistence(timeout: 10))
        app.buttons["Soon"].tap()
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        app.buttons["Delete reminder"].tap()
    }

    /// The real thing: iOS delivers while Mnesa is in the background, and a tap opens Mnesa and confirms the delivery.
    func testIOSDeliversWhileMnesaIsInTheBackground() {
        app.buttons["New reminder"].tap()
        let title = app.textFields["Reminder"]
        type("Kettle", into: title)
        repeatEveryMinute()
        app.buttons["Save"].tap()
        allowNotifications()
        let card = app.buttons["Kettle"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))

        XCUIDevice.shared.press(.home)
        // The place where iOS shows a banner. Looking the banner up again for a tap can take longer than it stays.
        let banner = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.115))
        let alert = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Kettle'")).firstMatch
        // One look at the screen can take longer than a banner stays, so there are three alerts to see.
        let start = Date()
        XCTAssertTrue(alert.waitForExistence(timeout: 220), springboard.debugDescription)
        print("CHECK the first alert was seen after \(Int(Date().timeIntervalSince(start))) s")
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "delivered"
        picture.lifetime = .keepAlways
        add(picture)
        // A banner can leave just before the tap. The next one comes a minute later.
        for attempt in 1...3 {
            XCTAssertTrue(alert.waitForExistence(timeout: 100))
            banner.tap()
            if app.wait(for: .runningForeground, timeout: 15) { break }
            print("error: tap \(attempt) on the alert did not open Mnesa, waiting for the next alert")
        }
        XCTAssertEqual(app.state, .runningForeground)
        expect(card, contains: "Next:")

        // The buttons on the alert work without opening Mnesa.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(alert.waitForNonExistence(timeout: 20))
        for _ in 1...3 {
            XCTAssertTrue(alert.waitForExistence(timeout: 100))
            banner.press(forDuration: 1.5)
            if springboard.buttons["Stop"].waitForExistence(timeout: 10) { break }
            print("error: the press on the alert came too late, waiting for the next alert")
            XCUIDevice.shared.press(.home)
        }
        XCTAssertTrue(springboard.buttons["Stop"].exists)
        XCTAssertTrue(springboard.buttons["Pause"].exists)
        XCTAssertFalse(springboard.buttons["Okay"].exists)
        let buttons = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        buttons.name = "alert buttons"
        buttons.lifetime = .keepAlways
        add(buttons)
        springboard.buttons["Pause"].tap()
        sleep(5)
        XCTAssertNotEqual(app.state, .runningForeground)
        app.activate()
        expect(card, contains: "Paused")
        let settings = app.buttons["Settings"], returned = Date()
        if !settings.isHittable {
            print("CHECK something covers Mnesa: its own banner \(app.buttons["Pause reminder"].exists), an iOS alert \(alert.exists)")
        }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: settings)], timeout: 30), .completed, app.debugDescription)
        print("CHECK Settings can be tapped after \(String(format: "%.1f", Date().timeIntervalSince(returned))) s")
        settings.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Notification history'")).firstMatch.tap()
        let confirmed = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Kettle' AND NOT label CONTAINS 'Scheduled'")).firstMatch
        XCTAssertTrue(confirmed.waitForExistence(timeout: 15), app.debugDescription)
        screenshot("history")
        app.buttons["Clear history"].tap()
        XCTAssertTrue(app.staticTexts["Clear history?"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(confirmed.waitForExistence(timeout: 10))
        app.buttons["Clear history"].tap()
        XCTAssertTrue(app.staticTexts["Clear history?"].waitForExistence(timeout: 10))
        app.buttons["Clear history"].tap()
        XCTAssertTrue(app.staticTexts["No notifications yet."].waitForExistence(timeout: 15))
        app.buttons["Done"].tap()
        card.tap()
        app.swipeUp()
        app.buttons["Delete reminder"].tap()
        app.buttons["Delete reminder"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 15))
    }

    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// On a busy machine the first tap can come before the sheet has settled.
    private func type(_ text: String, into field: XCUIElement) {
        let hasFocus = NSPredicate { object, _ in (object as? XCUIElement)?.value(forKey: "hasKeyboardFocus") as? Bool == true }
        for attempt in 1...4 {
            field.tap()
            if XCTWaiter().wait(for: [expectation(for: hasFocus, evaluatedWith: field)], timeout: 8) == .completed { break }
            print("error: tap \(attempt) did not focus the field, trying again")
        }
        field.typeText(text)
    }

    private func repeatEveryMinute() {
        hideKeyboard()
        app.buttons["Repeat every unit"].tap()
        app.buttons["Minutes"].tap()
        let hint = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'Repeats until you pause or delete it.'")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["Repeat every"].value as? String, "1")
    }

    private func hideKeyboard() {
        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10))
    }

    /// Only the first save of a fresh installation asks.
    private func allowNotifications() {
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
    }

    private func expect(_ element: XCUIElement, contains text: String) {
        let matches = NSPredicate { object, _ in ((object as? XCUIElement)?.value as? String ?? "").contains(text) }
        let start = Date()
        let result = XCTWaiter().wait(for: [expectation(for: matches, evaluatedWith: element)], timeout: 45)
        // Also shown when it passes, so a slow change does not go unnoticed.
        print("CHECK “\(text)” after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        XCTAssertEqual(result, .completed, "\(element.value ?? "")")
    }
}
