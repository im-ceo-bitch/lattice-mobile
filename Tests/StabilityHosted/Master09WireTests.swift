import Foundation
import XCTest
@testable import iumrahBusiness

final class Master09WireTests: XCTestCase {
    func testLiveWorkerSnapshotsIfSupplied() throws {
        guard let folder = ProcessInfo.processInfo.environment["MASTER09_WIRE_DIR"] else {
            throw XCTSkip("Set MASTER09_WIRE_DIR to the captured local Worker responses")
        }
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath:folder), includingPropertiesForKeys:nil)
        var count = 0
        var states = Set<String>()
        for file in files where file.pathExtension == "json" {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:file)) as? [String:Any])
            let body = object["data"] as? [String:Any] ?? object
            guard body["ok"] as? Bool == true, body["orders"] != nil else { continue }
            let desk = try JSONDecoder().decode(Payables.self,from:JSONSerialization.data(withJSONObject:body))
            XCTAssertTrue(desk.valid(org:desk.org,uid:desk.uid),file.lastPathComponent)
            XCTAssertFalse(desk.valid(org:"other-" + desk.org,uid:desk.uid))
            count += 1
            for p in desk.payments { states.insert(p.status.rawValue) }
        }
        print("Master09 WASM to Swift",count,states.sorted())
        XCTAssertGreaterThan(count,0)
        XCTAssertTrue(states.contains("paid"))
    }
}
