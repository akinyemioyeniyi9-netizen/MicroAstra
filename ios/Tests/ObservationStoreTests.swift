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
    func testResultSetsKeepOriginalsAndDeleteAsOne()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ObservationStore(root:root)
        let a=Data([255,216,1,255,217]), b=Data([255,216,2,2,255,217])
        let png=Data([137,80,78,71,13,10,26,10,0])
        let stacked=try store.saveResult(instrument:.telescope,originals:[a,b],resultPNG:png,provenanceJSON:"{\"format\":\"x\"}",now:200)
        let single=try store.saveResult(instrument:.microscope,originals:[a],resultPNG:nil,provenanceJSON:"{}",now:201)
        let legacy=try store.save(instrument:.microscope,bytes:a,now:100)
        XCTAssertEqual(try ObservationStore(root:root).list().map(\.id),[single.id,stacked.id,legacy.id])
        let listed=try XCTUnwrap(try ObservationStore(root:root).list().first{$0.id==stacked.id})
        XCTAssertEqual(try listed.originals.map{try Data(contentsOf:$0)},[a,b])
        XCTAssertEqual(try Data(contentsOf:try XCTUnwrap(listed.result)),png)
        XCTAssertEqual(listed.url,listed.result)
        XCTAssertEqual(try String(contentsOf:try XCTUnwrap(listed.provenance)),"{\"format\":\"x\"}")
        XCTAssertNil(single.result); XCTAssertEqual(single.url,single.originals.first)
        try store.delete(id:stacked.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath:listed.url.deletingLastPathComponent().path))
        XCTAssertEqual(try store.list().map(\.id),[single.id,legacy.id])
        XCTAssertThrowsError(try store.saveResult(instrument:.microscope,originals:[Data([1])],resultPNG:nil,provenanceJSON:"{}",now:1))
        XCTAssertThrowsError(try store.saveResult(instrument:.microscope,originals:[a],resultPNG:Data([1,2,3,4,5,6,7,8]),provenanceJSON:"{}",now:1))
        XCTAssertThrowsError(try store.saveResult(instrument:.microscope,originals:[],resultPNG:nil,provenanceJSON:"{}",now:1))
        // A 16-frame Stars set saves; more than maxOriginals is refused.
        let stars=try store.saveResult(instrument:.telescope,originals:Array(repeating:a,count:16),resultPNG:png,provenanceJSON:"{}",now:202)
        XCTAssertEqual(stars.originals.count,16); try store.delete(id:stars.id)
        XCTAssertThrowsError(try store.saveResult(instrument:.telescope,originals:Array(repeating:a,count:ObservationStore.maxOriginals+1),resultPNG:nil,provenanceJSON:"{}",now:1))
        let stale=root.appendingPathComponent("Microscope_1_\(UUID().uuidString).result.pending")
        try FileManager.default.createDirectory(at:stale,withIntermediateDirectories:false)
        _=ObservationStore(root:root)
        XCTAssertFalse(FileManager.default.fileExists(atPath:stale.path))
        XCTAssertEqual(try store.list().count,2)
    }
    func testFailureAndGate()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ObservationStore(root:root)
        XCTAssertThrowsError(try store.save(instrument:.telescope,bytes:Data([1])))
        try Data([1]).write(to:root)
        XCTAssertThrowsError(try store.save(instrument:.telescope,bytes:Data([255,216,255,217])))
    }
}
