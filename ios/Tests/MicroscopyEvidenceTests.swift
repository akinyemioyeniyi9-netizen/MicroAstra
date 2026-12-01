import XCTest
@testable import MicroAstraFoundation
final class MicroscopyEvidenceTests:XCTestCase{
    func testAllOperationsRestricted(){for op in MicroscopyOperation.allCases{XCTAssertFalse(MicroscopyReadiness.available(op))}}
    func testMeasurementNeedsScaleAndFocus(){let missing=MicroscopyReadiness.missing(.measurement,MicroscopyEvidence());XCTAssertTrue(missing.contains("Known-scale reference"));XCTAssertTrue(missing.contains("Focus evidence"));XCTAssertTrue(missing.contains("Uncertainty evidence"))}
    func testAllPresentStillUnverified(){let v=EvidenceState.presentUnverified;let e=MicroscopyEvidence(original:v,geometry:v,focus:v,scaleReference:v,uncertainty:v,resolvedStructures:v,multipleViews:v);for op in MicroscopyOperation.allCases{XCTAssertTrue(MicroscopyReadiness.missing(op,e).isEmpty);XCTAssertFalse(MicroscopyReadiness.available(op))}}
    func test3DNeedsViewsAndResolution(){let missing=MicroscopyReadiness.missing(.microstructure3D,MicroscopyEvidence());XCTAssertTrue(missing.contains("Multiple views or focus-plane evidence"));XCTAssertTrue(missing.contains("Resolved structure evidence"))}
    func testNotesBounded(){XCTAssertEqual(MicroscopyNote.bounded(String(repeating:"a",count:700)).utf16.count,500);XCTAssertEqual(MicroscopyNote.bounded(String(repeating:"a",count:499)+"😀").utf16.count,499);XCTAssertEqual(MicroscopyNote.bounded("test"),"test")}
}
