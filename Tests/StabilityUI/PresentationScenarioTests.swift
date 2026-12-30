import XCTest

/// Opt-in only, on a dedicated simulator with presentation access already
/// saved and three empty demo trips. Never reads secrets or signs in.
final class PresentationScenarioTests: XCTestCase {
    @MainActor func testThreeDepartures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["IUMRAH_RUN_PRESENTATION_UI"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        func tap(_ key: String) {
            let button = app.buttons["demo." + key].firstMatch
            for _ in 0..<5 {
                if button.waitForExistence(timeout: 3), button.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(button.waitForExistence(timeout: 20), key)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true AND isEnabled == true"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, key)
            button.tap()
        }
        XCTAssertTrue(app.staticTexts["business.public.entry.title"].waitForExistence(timeout: 15))
        tap("open")
        for mode in ["manual", "hybrid", "iumrah"] {
            tap("pick." + mode)
            for step in ["plan", "sale", "advance", "order", "approve", "pay", "reconcile", "documents",
                         "gather", "depart", "return", "balance", "audit", "close", "done"] {
                if mode == "manual" && ["approve", "reconcile"].contains(step) { continue }
                tap(step)
            }
        }
        tap("compare")
        XCTAssertTrue(app.navigationBars["Сравнение выездов"].waitForExistence(timeout: 5))
    }
}
