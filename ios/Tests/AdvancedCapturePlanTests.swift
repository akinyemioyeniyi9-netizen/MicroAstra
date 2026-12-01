import XCTest
@testable import MicroAstraFoundation
final class AdvancedCapturePlanTests:XCTestCase{
    func profile(raw:Reported = .reported,burst:Reported = .reported,jpeg:Reported = .reported)->CameraProfile{
        CameraProfile(id:"rear",label:"Rear",jpeg:jpeg,raw:raw,burst:burst,focus:NumericRange(min:0,max:1),focusUnit:"normalised",iso:NumericRange(min:100,max:800),exposureNs:NumericRange(min:1000,max:10000000),focalLengthsMm:[])
    }
    func testValidRawPlan(){let r=AdvancedCapturePlan.review(profile(),CaptureRequestPlan(cameraId:"rear",preferRaw:true,frames:8,focus:0.5,iso:400,exposureNs:10000));XCTAssertTrue(r.valid);XCTAssertEqual(r.format,.dng)}
    func testUnknownRawFallback(){let r=AdvancedCapturePlan.review(profile(raw:.unknown),CaptureRequestPlan(cameraId:"rear",preferRaw:true));XCTAssertEqual(r.format,.jpeg);XCTAssertFalse(r.notes.isEmpty)}
    func testUnsupportedBurst(){XCTAssertFalse(AdvancedCapturePlan.review(profile(burst:.unknown),CaptureRequestPlan(cameraId:"rear",frames:2)).valid)}
    func testInvalidNumbersAndLens(){for q in [CaptureRequestPlan(cameraId:"other"),CaptureRequestPlan(cameraId:"rear",frames:9),CaptureRequestPlan(cameraId:"rear",focus:.nan),CaptureRequestPlan(cameraId:"rear",iso:100),CaptureRequestPlan(cameraId:"rear",focus:2)]{XCTAssertFalse(AdvancedCapturePlan.review(profile(),q).valid)}}
    func testUnknownOutput(){XCTAssertFalse(AdvancedCapturePlan.review(profile(raw:.unknown,jpeg:.unknown),CaptureRequestPlan(cameraId:"rear",preferRaw:true)).valid)}
    func testProvenance(){let p=FrameProvenance(cameraId:"rear",format:.dng,width:1,height:1,sensorTimestampNs:-1,exposureNs:nil,iso:nil,focus:nil,focusUnit:"",focalLengthMm:nil,clockDomain:"unknown",frameIndex:0,frameCount:1);XCTAssertFalse(p.valid)}
}
