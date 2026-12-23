import XCTest

/// Runs against the signed-out distribution configuration, without injecting
/// launch arguments or changing EndpointConfig. Never submits credentials.
final class BusinessLaunchUITests: XCTestCase {
    @MainActor private func assertPublicEntry(_ app: XCUIApplication,
                                             file: StaticString = #filePath, line: UInt = #line) {
        let title = app.staticTexts["business.public.entry.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 12), "Public entry missing", file: file, line: line)
        XCTAssertEqual(app.state, .runningForeground, file: file, line: line)
        XCTAssertTrue(app.textFields["business.public.entry.email"].exists, file: file, line: line)
        XCTAssertTrue(app.secureTextFields["business.public.entry.password"].exists, file: file, line: line)
        XCTAssertTrue(app.segmentedControls["business.public.entry.mode"].buttons["Регистрация"].exists, file: file, line: line)
        XCTAssertFalse(app.staticTexts["Подключение готовится"].exists, file: file, line: line)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "helloiumrah")).firstMatch.exists, file: file, line: line)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "superadmin")).firstMatch.exists, file: file, line: line)
        for field in app.textFields.allElementsBoundByIndex {
            XCTAssertFalse((field.value as? String ?? "").lowercased().contains("helloiumrah"), file: file, line: line)
        }
    }

    @MainActor func testTwentyColdLaunches() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for _ in 0..<20 {
            app.launch()
            assertPublicEntry(app)
            app.terminate()
        }
    }

    @MainActor func testPersonalRegistrationStartsWithEmail() {
        let app = XCUIApplication()
        app.launch()
        assertPublicEntry(app)
        let email = app.textFields["business.public.entry.email"]
        email.tap(); email.typeText("test@example.com")
        let button = app.segmentedControls["business.public.entry.mode"].buttons["Регистрация"]
        if !button.isHittable { app.swipeUp() }
        button.tap()
        XCTAssertEqual(app.staticTexts["business.public.entry.title"].label, "Создайте аккаунт")
        XCTAssertEqual(app.textFields["business.public.entry.email"].value as? String, "test@example.com")
        XCTAssertFalse(app.buttons["business.public.company.create"].exists)
        XCTAssertFalse(app.buttons["business.public.company.join"].exists)
        XCTAssertFalse(app.secureTextFields["business.public.entry.password"].exists)
        XCTAssertEqual(app.buttons["business.public.entry.submit"].label, "Получить код")
        app.terminate()
    }

    @MainActor func testBackgroundForegroundAndRotation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        assertPublicEntry(app)
        XCUIDevice.shared.press(.home)
        app.activate()
        assertPublicEntry(app)
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        XCUIDevice.shared.orientation = .landscapeLeft
        assertPublicEntry(app)
        XCUIDevice.shared.orientation = .portrait
        assertPublicEntry(app)
    }
}
