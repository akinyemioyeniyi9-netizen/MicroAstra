import XCTest
@testable import MicroAstraFoundation
final class TelescopeDisplayTests:XCTestCase{
    func testZoomAndPanBounds(){let d=TelescopeDisplay.initial;XCTAssertEqual(d.pan(1,1),d);let z=d.zoomBy(100)!;XCTAssertEqual(z.zoom,4);XCTAssertEqual(z.pan(100,0)?.x,1.5);XCTAssertEqual(z.pan(0,-100)?.y,-1.5);XCTAssertEqual(z.pan(100,-100)?.zoomBy(-100),d)}
    func testInvalidValues(){XCTAssertNil(TelescopeDisplay(zoom:.nan));XCTAssertNil(TelescopeDisplay(x:0.1));XCTAssertNil(TelescopeDisplay.initial.pan(.infinity,0));XCTAssertNil(TelescopeDisplay.initial.zoomBy(.nan))}
    func testPlanningNeverEnablesLive(){for target in TelescopeTarget.allCases{for ack in [false,true]{XCTAssertEqual(TelescopeSafety.eligibleForPlanning(target,ack),target == .terrestrial && ack);XCTAssertFalse(TelescopeSafety.liveAvailable)}}}
}
