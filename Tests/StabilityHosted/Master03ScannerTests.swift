import XCTest
@testable import iumrahBusiness
#if canImport(UIKit)
import UIKit
#endif

final class Master03ScannerTests: XCTestCase {
    private let top = "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"
    private let bottom = "L898902C36UTO7408122F1204159ZE184226B<<<<<10"
    private let other = "L898902C47UTO7408122F1204159ZE184226B<<<<<18"
    private func rows(_ texts: [String], confidence: Float = 0.99) -> [ActiveSaleScanReview.Line] {
        texts.map { .init(text: $0, confidence: confidence) }
    }

    func testSamePassportAcrossPagesAndNonMRZPages() {
        var review = ActiveSaleScanReview()
        review.inspect(rows([top, bottom]))
        review.inspect(rows(["Notes"]))
        review.inspect(rows([top, bottom]))
        XCTAssertEqual(review.passport?.passport, "L898902C3")
        XCTAssertEqual(review.passport?.verified, false)
        XCTAssertFalse(review.multiplePassports)
    }

    func testMultiplePassportsOnSameOrDifferentPagesAreBlocked() {
        for pages in [[[top, bottom, top, other]], [[top, bottom], [top, other]]] {
            var review = ActiveSaleScanReview()
            for page in pages { review.inspect(rows(page)) }
            XCTAssertTrue(review.multiplePassports)
            XCTAssertNil(review.passport)
        }
    }

    func testNeverJoinDifferentPagesOrReuseFailedRead() {
        var separate = ActiveSaleScanReview()
        separate.inspect(rows([top]))
        separate.inspect(rows([bottom]))
        XCTAssertNil(separate.passport)

        var failed = ActiveSaleScanReview()
        failed.inspect(rows([top, bottom]))
        XCTAssertNotNil(failed.passport)
        failed.inspect(nil)
        XCTAssertNil(failed.passport)
    }

    func testLowConfidenceDamageOrUncheckedFieldRequiresManualEntry() {
        for lines in [rows([top, bottom], confidence: 0.2),
                      rows([top, bottom.replacingOccurrences(of: "C36", with: "C37")]),
                      rows([top, bottom.replacingOccurrences(of: "UTO", with: "UT0")]),
                      rows([top.replacingOccurrences(of: "ANNA", with: "ANN4"), bottom]),
                      rows([top, bottom.replacingOccurrences(of: "2F1", with: "2Q1")])] {
            var review = ActiveSaleScanReview()
            review.inspect(lines)
            XCTAssertNil(review.passport)
        }
    }

    #if canImport(UIKit)
    func testInvalidDataCannotBecomeAPartialDocument() async {
        let empty = await ActiveSaleScan.processed([])
        let broken = await ActiveSaleScan.processed([Data([1, 2, 3])])
        let tooMany = await ActiveSaleScan.processed(Array(repeating: Data([1]), count: 5))
        XCTAssertNil(empty)
        XCTAssertNil(broken)
        XCTAssertNil(tooMany)
    }

    @MainActor func testBlankImageAllowsManualEntryAndRespectsCancellation() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        }
        let input = try XCTUnwrap(image.pngData())
        let page = await ActiveSaleScan.processed([input])
        XCTAssertEqual(page?.pages.count, 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(page?.pages.first).count, 300000)
        XCTAssertNil(page?.passport)
        XCTAssertEqual(page?.multiplePassports, false)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ActiveSaleScan.processed([input])
        }.value
        XCTAssertNil(cancelled)
    }
    #endif
}
