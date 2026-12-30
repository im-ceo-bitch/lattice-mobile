import XCTest

/// Opt in on a signed-in simulator with an authorized test employee.
/// Every money command is gated by the successful sample-only passport step.
final class PresentationScenarioTests: XCTestCase {
    @MainActor func testThreeDepartures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["IUMRAH_RUN_PRESENTATION_UI"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        func locate(_ element: XCUIElement, up: Bool = false) {
            for index in 0..<14 {
                if element.waitForExistence(timeout: index == 0 ? 3 : 0.45), element.isHittable { return }
                if (index < 7) == up { app.swipeDown() } else { app.swipeUp() }
            }
            XCTFail("Missing or obscured control: \(element)")
        }
        func tap(_ key: String, confirm: Bool = false, up: Bool = false) {
            let button = app.buttons["sale." + key].firstMatch
            locate(button, up: up)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true AND isEnabled == true"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, key)
            let label = button.label
            button.tap()
            if confirm {
                let approval = app.buttons["sale.approve"].firstMatch
                if approval.waitForExistence(timeout: 2), approval.isHittable { approval.tap() }
                else {
                    let fallback = app.sheets.buttons[label].firstMatch
                    XCTAssertTrue(fallback.waitForExistence(timeout: 3))
                    fallback.tap()
                }
            }
        }
        let tab = app.tabBars.buttons["Брони"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        for mode in ["manual", "hybrid", "iumrah"] {
            tap("create", up: true)
            tap("sample")
            tap("mode." + mode)
            tap("start")
            tap("contact")
            tap("verify.1")
            tap("reserve", confirm: true)
            tap("advance")
            tap("cash", confirm: true)
            if mode != "iumrah" { tap("direct", confirm: true) }
            if mode != "manual" {
                tap("order")
                tap("confirm")
                tap("pay", confirm: true)
                tap("reconcile", confirm: true)
            }
            for action in ["documents", "gather", "depart", "return"] { tap(action) }
            let method = app.segmentedControls.buttons[mode == "manual" ? "Перевод" : "iumrah Pay"].firstMatch
            locate(method, up: true)
            method.tap()
            tap("full")
            tap("online", confirm: true)
            tap("audit", confirm: true)
            tap("close", confirm: true)
            locate(app.descendants(matching: .any)["sale.closed"].firstMatch, up: true)
            app.navigationBars.buttons.firstMatch.tap()
        }
    }
}
