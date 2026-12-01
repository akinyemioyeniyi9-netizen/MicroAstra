import Foundation
import XCTest
@testable import MicroAstraFoundation
final class LaboratoryRecordTests:XCTestCase{
    private func item(_ id:String,_ instrument:Instrument,_ time:Int64)->Observation{
        Observation(id:UUID(uuidString:id)!,instrument:instrument,createdMillis:time,url:URL(fileURLWithPath:"/unused"))
    }
    func testHistoryFiltersAndSorts(){
        let a=item("00000000-0000-0000-0000-000000000001",.microscope,10)
        let b=item("00000000-0000-0000-0000-000000000002",.telescope,20)
        let c=item("00000000-0000-0000-0000-000000000003",.microscope,10)
        XCTAssertEqual(LaboratoryRecord.history([c,a,b],filter:.all),[b,a,c])
        XCTAssertEqual(LaboratoryRecord.history([c,a,b],filter:.microscope),[a,c])
        XCTAssertEqual(LaboratoryRecord.history([c,a,b],filter:.telescope),[b])
    }
    func testBoundedNote(){
        XCTAssertEqual(LaboratoryRecord.boundedNote(String(repeating:"a",count:501)).utf16.count,500)
        XCTAssertEqual(LaboratoryRecord.boundedNote(String(repeating:"a",count:499)+"😀"),String(repeating:"a",count:499))
        XCTAssertEqual(LaboratoryRecord.boundedNote("😀"),"😀")
    }
    func testReportExplicitlyUnverified(){
        let a=item("00000000-0000-0000-0000-000000000001",.microscope,10)
        let report=LaboratoryRecord.report(a,note:"My note")
        XCTAssertTrue(report.hasPrefix("DRAFT — NOT A VALIDATED SCIENTIFIC REPORT"))
        XCTAssertTrue(report.contains("capture provenance unverified"))
        XCTAssertTrue(report.contains("Scientific measurements: unavailable"))
        XCTAssertTrue(report.hasSuffix("My note"))
        XCTAssertEqual(report,LaboratoryRecord.report(a,note:"My note"))
        XCTAssertFalse(report.contains("/unused"))
    }
}
