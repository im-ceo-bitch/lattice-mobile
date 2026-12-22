import Foundation
import XCTest

/// Native regression cases; run on macOS with the existing logic-only test target.
final class BusinessStabilityNativeTests: XCTestCase {
    func testRejectDuplicateAndEmptyIdentifiers() {
        XCTAssertTrue(BusinessStabilityValidation.uniqueNonEmptyIDs(["one", "two"]))
        XCTAssertFalse(BusinessStabilityValidation.uniqueNonEmptyIDs(["one", "one"]))
        XCTAssertFalse(BusinessStabilityValidation.uniqueNonEmptyIDs([" "]))
    }

    func testTravelerArithmeticCannotTrap() {
        XCTAssertEqual(BusinessStabilityValidation.nonnegativeSum([1, 2, 0]), 3)
        XCTAssertEqual(BusinessStabilityValidation.nonnegativeSum([0]), 0)
        XCTAssertNil(BusinessStabilityValidation.nonnegativeSum([Int.max, 1]))
        XCTAssertNil(BusinessStabilityValidation.nonnegativeSum([-1, 2]))
    }

    func testPercentConversionCannotTrap() {
        XCTAssertEqual(BusinessStabilityValidation.percentageInteger(0.07), 7)
        XCTAssertNil(BusinessStabilityValidation.percentageInteger(.infinity))
        XCTAssertNil(BusinessStabilityValidation.percentageInteger(.nan))
        XCTAssertNil(BusinessStabilityValidation.percentageInteger(.greatestFiniteMagnitude))
        XCTAssertNil(BusinessStabilityValidation.percentageInteger(-0.1))
    }

    func testDeclaredResponseLengthRejectedBeforeReading() {
        XCTAssertThrowsError(try BusinessBoundedResponse.Accumulator(maximumBytes: 3, expectedLength: 4))
        XCTAssertThrowsError(try BusinessBoundedResponse.Accumulator(maximumBytes: 0, expectedLength: -1))
    }

    func testStreamCapRejectsNextByteWithoutGrowingBuffer() throws {
        var body = try BusinessBoundedResponse.Accumulator(maximumBytes: 3, expectedLength: -1)
        for byte in [UInt8(1), 2, 3] { try body.append(byte) }
        XCTAssertEqual(body.data, Data([1, 2, 3]))
        XCTAssertThrowsError(try body.append(4))
        XCTAssertEqual(body.data.count, 3)
    }

    func testLyingContentLengthDoesNotBypassCap() throws {
        var body = try BusinessBoundedResponse.Accumulator(maximumBytes: 2, expectedLength: 1)
        try body.append(1)
        try body.append(2)
        XCTAssertThrowsError(try body.append(3))
        XCTAssertEqual(body.data.count, 2)
    }
}
