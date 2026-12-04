import XCTest
@testable import NavigationOverlayKit

final class MotionTests: XCTestCase {
    func testEndpoints() {
        let a = OverlayMotion.Frame(progress: 0), b = OverlayMotion.Frame(progress: 1)
        XCTAssertEqual(a.background, 0); XCTAssertEqual(a.menuOpacity, 0)
        XCTAssertEqual(a.menuPosition, 0); XCTAssertEqual(a.menuFocus, 0)
        XCTAssertEqual(a.controls, 0); XCTAssertEqual(a.originalControls, 1)
        XCTAssertEqual(b.background, 1); XCTAssertEqual(b.menuOpacity, 1)
        XCTAssertEqual(b.menuPosition, 1); XCTAssertEqual(b.menuFocus, 1)
        XCTAssertEqual(b.controls, 1); XCTAssertEqual(b.originalControls, 0)
    }
    func testAllChannelsMonotonicAndBounded() {
        var prev = OverlayMotion.Frame(progress: 0)
        for i in 1...1000 {
            let f = OverlayMotion.Frame(progress: Double(i)/1000)
            for (a,b) in [(prev.background,f.background),(prev.menuOpacity,f.menuOpacity),(prev.menuPosition,f.menuPosition),(prev.menuFocus,f.menuFocus),(prev.controls,f.controls),(f.originalControls,prev.originalControls)] {
                XCTAssertGreaterThanOrEqual(b + 1e-12,a); XCTAssertTrue((0...1).contains(b))
            }
            prev = f
        }
    }
    func testBackdropLeadsMenu() {
        let f = OverlayMotion.Frame(progress: 0.15)
        XCTAssertGreaterThan(f.background,0); XCTAssertEqual(f.menuOpacity,0)
    }
    func testControlsIndependent() {
        let f = OverlayMotion.Frame(progress: 0.5)
        XCTAssertEqual(f.originalControls,0); XCTAssertNotEqual(f.controls,f.menuFocus)
    }
    func testClamp() {
        XCTAssertEqual(OverlayMotion.clamp(-1),0); XCTAssertEqual(OverlayMotion.clamp(2),1)
        XCTAssertEqual(OverlayMotion.clamp(.nan),0); XCTAssertEqual(OverlayMotion.clamp(.infinity),0)
    }
    func testDegeneratePhase() {
        XCTAssertEqual(OverlayMotion.phase(0.2,0.4,0.4),0)
        XCTAssertEqual(OverlayMotion.phase(0.5,0.4,0.4),1)
    }
    func testSettle() {
        XCTAssertEqual(OverlayMotion.settle(0),0); XCTAssertEqual(OverlayMotion.settle(1),1)
        for i in 1...1000 { XCTAssertGreaterThanOrEqual(OverlayMotion.settle(Double(i)/1000),OverlayMotion.settle(Double(i-1)/1000)) }
    }
    func testDragBoundsAndReversal() {
        XCTAssertEqual(OverlayMotion.dragProgress(origin: 0.4, translation: 100, distance: 250),0.8,accuracy: 1e-12)
        XCTAssertEqual(OverlayMotion.dragProgress(origin: 0.4, translation: -100, distance: 250),0,accuracy: 1e-12)
        XCTAssertEqual(OverlayMotion.dragProgress(origin: 0.4, translation: 2000, distance: 250),1)
        XCTAssertEqual(OverlayMotion.dragProgress(origin: 0.8, translation: -50, distance: 250),0.6,accuracy: 1e-12)
    }
    func testShortGestureReturns() {
        XCTAssertFalse(OverlayMotion.destination(progress: 0.1,predictedProgress: 0.15,wasOpen: false))
        XCTAssertTrue(OverlayMotion.destination(progress: 0.9,predictedProgress: 0.85,wasOpen: true))
    }
    func testLongGestureCompletes() {
        XCTAssertTrue(OverlayMotion.destination(progress: 0.55,predictedProgress: 0.55,wasOpen: false))
        XCTAssertFalse(OverlayMotion.destination(progress: 0.4,predictedProgress: 0.4,wasOpen: true))
    }
    func testFastFlick() {
        XCTAssertTrue(OverlayMotion.destination(progress: 0.15,predictedProgress: 0.75,wasOpen: false))
        XCTAssertFalse(OverlayMotion.destination(progress: 0.85,predictedProgress: 0.2,wasOpen: true))
    }
    func testThresholdHysteresis() {
        XCTAssertTrue(OverlayMotion.destination(progress: 0.5,predictedProgress: 0.5,wasOpen: false))
        XCTAssertFalse(OverlayMotion.destination(progress: 0.5,predictedProgress: 0.5,wasOpen: true))
    }
    func testBusinessFullWidthOpeningAndDirection() {
        let reference = OverlayConfiguration.reference
        XCTAssertFalse(OverlayMotion.acceptsOpeningDrag(x: 40, y: 2, start: 175, configuration: reference))
        XCTAssertTrue(OverlayMotion.acceptsOpeningDrag(x: 40, y: 2, start: 10, configuration: reference))
        let business = OverlayConfiguration(openingAnywhere: true, openingAxisRatio: 1.65)
        for start in [0.0, 160.0, 320.0] {
            XCTAssertTrue(OverlayMotion.acceptsOpeningDrag(x: 40, y: 2, start: start, configuration: business))
            XCTAssertFalse(OverlayMotion.acceptsOpeningDrag(x: -40, y: 2, start: start, configuration: business))
            XCTAssertFalse(OverlayMotion.acceptsOpeningDrag(x: 15, y: 30, start: start, configuration: business))
            XCTAssertFalse(OverlayMotion.acceptsOpeningDrag(x: 20, y: 15, start: start, configuration: business))
        }
    }
    func testDisabledOpeningOverridesFullWidth() {
        let disabled = OverlayConfiguration(edgeSwipeEnabled: false, openingAnywhere: true)
        XCTAssertFalse(OverlayMotion.acceptsOpeningDrag(x: 100, y: 0, start: 0, configuration: disabled))
        XCTAssertFalse(OverlayMotion.acceptsOpeningDrag(x: 100, y: 0, start: 180, configuration: disabled))
    }
}
