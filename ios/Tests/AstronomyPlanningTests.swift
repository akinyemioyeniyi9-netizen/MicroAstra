import XCTest
@testable import MicroAstraFoundation
final class AstronomyPlanningTests:XCTestCase{
    func testNonSolarPlanningOnly(){for t in AstronomyTarget.allCases{for ack in [false,true]{XCTAssertEqual(AstronomyPlan(target:t,acknowledged:ack)?.eligibleForPlanning,ack && t != .solar && t != .unknown)}}}
    func testCountBounds(){XCTAssertNil(AstronomyPlan(frames:0));XCTAssertNil(AstronomyPlan(frames:9));XCTAssertEqual(AstronomyPlan(frames:8)?.frames,8)}
    func testOperationsAlwaysRestricted(){for op in AstronomyOperation.allCases{XCTAssertFalse(AstronomyReadiness.available(op));XCTAssertTrue(AstronomyReadiness.requirements(op).contains("Validated device and original provenance"))}}
    func testAngularNeedsCalibration(){XCTAssertTrue(AstronomyReadiness.requirements(.angularMeasurement).contains("Calibrated camera intrinsics and orientation"))}
    func testStackingNeedsBaseline(){XCTAssertTrue(AstronomyReadiness.requirements(.exposureStack).contains("Matched single-exposure baseline"))}
}
