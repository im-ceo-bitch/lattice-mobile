import XCTest
@testable import iumrahBusiness

final class BusinessActiveSaleTests: XCTestCase {
    func testICAOReferenceMRZAndManualVerification() throws {
        let lines = ["P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", "L898902C36UTO7408122F1204159ZE184226B<<<<<10"]
        let fields = try XCTUnwrap(ActiveSaleMRZ.parse(lines))
        XCTAssertEqual(fields.firstName, "ANNA MARIA")
        XCTAssertEqual(fields.lastName, "ERIKSSON")
        XCTAssertEqual(fields.passport, "L898902C3")
        XCTAssertEqual(fields.nationality, "UTO")
        XCTAssertFalse(fields.verified)
        XCTAssertFalse(fields.ready)
        var bad = lines
        bad[1] = "L898902C37UTO7408122F1204159ZE184226B<<<<<10"
        XCTAssertNil(ActiveSaleMRZ.parse(bad))
    }
    func testEmptyAndTruncatedMRZDoNotAutofill() {
        XCTAssertNil(ActiveSaleMRZ.parse([]))
        XCTAssertNil(ActiveSaleMRZ.parse(["P<UTO", "L898902C36"]))
    }
}
