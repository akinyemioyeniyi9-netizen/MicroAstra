import XCTest
@testable import MicroAstraFoundation
final class MicroscopeDisplayTests:XCTestCase{
    func testInitialAndBounds(){let d=MicroscopeDisplay.initial;XCTAssertEqual(d.zoom,1);XCTAssertEqual(d.contrast,1);XCTAssertEqual(d.zoomBy(100)?.zoom,4);XCTAssertEqual(d.zoomBy(-100)?.zoom,1);XCTAssertEqual(d.contrastBy(100)?.contrast,1.25);XCTAssertEqual(d.contrastBy(-100)?.contrast,0.75)}
    func testInvalidPreferences(){XCTAssertNil(MicroscopeDisplay(zoom:.nan));XCTAssertNil(MicroscopeDisplay(contrast:.infinity));XCTAssertNil(MicroscopeDisplay.initial.zoomBy(.nan));XCTAssertNil(MicroscopeDisplay.initial.contrastBy(-.infinity))}
    func testImmutableSource(){let d=MicroscopeDisplay.initial;let updated=d.zoomBy(0.25)?.contrastBy(0.125);XCTAssertEqual(d.zoom,1);XCTAssertEqual(d.contrast,1);XCTAssertEqual(updated?.zoom,1.25);XCTAssertEqual(updated?.contrast,1.125)}
}
