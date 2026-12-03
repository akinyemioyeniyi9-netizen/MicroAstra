import XCTest
@testable import MicroAstraFoundation
// Plan review cases live in shared/conformance/app_logic.json (SharedConformanceTests). These cover
// inputs JSON cannot express (NaN) and the Swift-only provenance validator.
final class AdvancedCapturePlanTests:XCTestCase{
    func testNaNFocusRejected(){
        let p=CameraProfile(id:"rear",label:"Rear",jpeg:.reported,raw:.reported,burst:.reported,focus:NumericRange(min:0,max:1),focusUnit:"normalised",iso:nil,exposureNs:nil,focalLengthsMm:[])
        XCTAssertFalse(AdvancedCapturePlan.review(p,CaptureRequestPlan(cameraId:"rear",focus:.nan)).valid)
    }
    func testProvenance(){let p=FrameProvenance(cameraId:"rear",format:.dng,width:1,height:1,sensorTimestampNs:-1,exposureNs:nil,iso:nil,focus:nil,focusUnit:"",focalLengthMm:nil,clockDomain:"unknown",frameIndex:0,frameCount:1);XCTAssertFalse(p.valid)}
}
