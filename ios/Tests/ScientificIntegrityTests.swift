import Foundation
import XCTest
@testable import MicroAstraFoundation
final class ScientificIntegrityTests:XCTestCase{
    func testEveryScientificOutputRemainsUnavailable(){
        for op in ScientificOutput.allCases{for origin in ImageOrigin.allCases{XCTAssertFalse(ScientificIntegrity.outputAvailable(op,origin:origin))}}
        XCTAssertEqual(ScientificIntegrity.origin(selected:false),.synthetic)
        XCTAssertEqual(ScientificIntegrity.origin(selected:true),.localUnverified)
    }
    func testCurrentFingerprintReadOnlyAndChangesWithBytes()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ObservationStore(root:root)
        let bytes=Data([255,216,1,2,255,217])
        let item=try store.save(instrument:.microscope,bytes:bytes,now:123)
        let first=try store.inspectIntegrity(id:item.id,instrument:.microscope)
        XCTAssertEqual(first.length,6);XCTAssertEqual(first.createdMillis,123);XCTAssertEqual(first.sha256.count,64)
        XCTAssertEqual(try Data(contentsOf:item.url),bytes)
        XCTAssertEqual(first,try store.inspectIntegrity(id:item.id,instrument:.microscope))
        XCTAssertThrowsError(try store.inspectIntegrity(id:item.id,instrument:.telescope))
        try Data([255,216,3,2,255,217]).write(to:item.url)
        XCTAssertNotEqual(first.sha256,try store.inspectIntegrity(id:item.id,instrument:.microscope).sha256)
        try store.delete(id:item.id)
        XCTAssertThrowsError(try store.inspectIntegrity(id:item.id,instrument:.microscope))
    }
    func testEmptyAndOverBudgetRejected()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ObservationStore(root:root)
        let item=try store.save(instrument:.telescope,bytes:Data([255,216,255,217]))
        let handle=try FileHandle(forWritingTo:item.url)
        defer{try? handle.close()}
        try handle.truncate(atOffset:UInt64(ScientificIntegrity.maximumInspectionBytes+1))
        XCTAssertThrowsError(try store.inspectIntegrity(id:item.id,instrument:.telescope))
        try handle.truncate(atOffset:0)
        XCTAssertThrowsError(try store.inspectIntegrity(id:item.id,instrument:.telescope))
    }
}
