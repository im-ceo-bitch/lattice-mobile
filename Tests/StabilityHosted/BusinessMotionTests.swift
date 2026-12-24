import Foundation
import XCTest
@testable import iumrahBusiness

final class BusinessMotionTests: XCTestCase {
    func testRestGeometryAndAllProfilesThroughoutExpansion() throws {
        let base = BusinessOrganicGeometry.dots
        XCTAssertEqual(base.count, 21)
        XCTAssertEqual(Set(base.map(\.id)).count, 21)
        for profile in BusinessOrganicGeometry.Profile.allCases {
            for slot in 0..<5 {
                for step in 0...100 {
                    let moment = BusinessOrganicGeometry.deformed(slot: slot, profile: profile,
                        expansion: Double(step) / 100)
                    XCTAssertEqual(moment.dots.count, 21)
                    for (i, dot) in moment.dots.enumerated() {
                        XCTAssertGreaterThan(dot.radius, 0)
                        XCTAssertLessThanOrEqual(abs(dot.x) + dot.radius, BusinessOrganicGeometry.center)
                        XCTAssertLessThanOrEqual(abs(dot.y) + dot.radius, BusinessOrganicGeometry.center)
                        for other in moment.dots.dropFirst(i + 1) {
                            XCTAssertGreaterThanOrEqual(hypot(dot.x - other.x, dot.y - other.y),
                                dot.radius + other.radius, "Overlapping circles in \(profile), slot \(slot), step \(step)")
                        }
                    }
                    if step == 0 { XCTAssertEqual(moment.dots, base) }
                }
                let full = BusinessOrganicGeometry.deformed(slot: slot, profile: profile, expansion: 1)
                let active = try XCTUnwrap(full.active)
                let original = try XCTUnwrap(base.first { $0.id == active.id })
                XCTAssertEqual(active.radius / original.radius, profile.scale, accuracy: 0.00001)
            }
        }
    }

    func testReduceMotionAndOneShotRestoreMark() {
        let base = BusinessOrganicGeometry.dots
        XCTAssertEqual(BusinessOrganicGeometry.moment(elapsed: 2, profile: .organic,
            reduceMotion: true).dots, base)
        XCTAssertEqual(BusinessOrganicGeometry.moment(elapsed: 1.12, profile: .organic,
            duration: 1.12, once: true).dots, base)
        XCTAssertEqual(BusinessOrganicGeometry.moment(elapsed: 2, profile: .organic,
            symbolsAvailable: false).dots, base)
        XCTAssertEqual(BusinessOrganicGeometry.moment(elapsed: 0, profile: .organic).dots, base)
        XCTAssertEqual(BusinessOrganicGeometry.moment(elapsed: 2.8, profile: .organic).dots, base)
    }

    func testAgencyPaletteIsScopedAndContrasting() {
        let light = BusinessOrbitPalette.platform()
        XCTAssertEqual(light.stops, BusinessAnimationPalette.orbit)
        for dark in [false, true] {
            let surface: UInt32 = dark ? 0x1C1C1E : 0xFFFFFF
            for hex in ["#176B52", "#B83356", "#FFFFFF", "#000000", "#FFFF00", "#101010", "#175CD3"] {
                let palette = BusinessOrbitPalette.agency(hex: hex, dark: dark)
                XCTAssertTrue(palette.isAgency)
                for rgb in palette.stops {
                    XCTAssertGreaterThanOrEqual(BusinessOrbitPalette.contrast(rgb, surface), 3)
                    let glyph: UInt32 = BusinessOrbitPalette.usesDarkGlyph(on: rgb) ? 0 : 0xFFFFFF
                    XCTAssertGreaterThanOrEqual(BusinessOrbitPalette.contrast(rgb, glyph), 4.5)
                }
                XCTAssertEqual(palette.sample(at: -Double.pi / 2), palette.stops[0])
                XCTAssertEqual(palette.sample(at: -Double.pi / 2 + 2 * Double.pi), palette.stops[0])
            }
            for hex in [nil, "#XYZ123", "#12", "#+FFFFF"] as [String?] {
                XCTAssertEqual(BusinessOrbitPalette.agency(hex: hex, dark: dark),
                               BusinessOrbitPalette.platform(dark: dark))
            }
        }
        XCTAssertEqual(BusinessOrbitPalette.platform(), light)
    }
}
