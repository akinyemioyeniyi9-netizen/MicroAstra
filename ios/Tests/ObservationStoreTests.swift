import XCTest
import Foundation
@testable import MicroAstraFoundation
final class ObservationStoreTests:XCTestCase {
    func testOriginalRetentionAndDeletion()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ObservationStore(root:root)
        let bytes=Data([255,216,1,2,255,217])
        let a=try store.save(instrument:.microscope,bytes:bytes,now:123)
        let b=try store.save(instrument:.telescope,bytes:bytes,now:124)
        XCTAssertEqual(try Data(contentsOf:a.url),bytes)
        XCTAssertEqual(try ObservationStore(root:root).list(),[b,a])
        XCTAssertEqual(try ObservationStore(root:root).list().map { try Data(contentsOf:$0.url) },[bytes,bytes])
        try store.delete(id:a.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath:a.url.path))
        XCTAssertThrowsError(try store.delete(id:a.id))
        XCTAssertEqual(try store.list(),[b])
    }
    func testFailureAndGate()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ObservationStore(root:root)
        XCTAssertThrowsError(try store.save(instrument:.telescope,bytes:Data([1])))
        try Data([1]).write(to:root)
        XCTAssertThrowsError(try store.save(instrument:.telescope,bytes:Data([255,216,255,217])))
        for bits in 0..<16{
            XCTAssertEqual(CaptureGate.canOpen(validationEnabled:bits&1 != 0,acknowledged:bits&2 != 0,permissionGranted:bits&4 != 0,available:bits&8 != 0),bits==15)
        }
    }
}
