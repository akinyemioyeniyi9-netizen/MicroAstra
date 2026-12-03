import XCTest
@testable import MicroAstraFoundation
// Eligibility, limitations and restrictions are covered by SharedConformanceTests (shared with Android).
final class AstronomyPlanningTests:XCTestCase{
    func testCountBounds(){XCTAssertNil(AstronomyPlan(frames:0));XCTAssertNil(AstronomyPlan(frames:9));XCTAssertEqual(AstronomyPlan(frames:8)?.frames,8)}
}
