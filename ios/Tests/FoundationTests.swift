import XCTest
import MicroAstraFoundation
final class FoundationTests: XCTestCase {
    func testABIVersion() { XCTAssertEqual(EngineBridge.abiVersion, 1) }
}
