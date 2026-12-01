import XCTest
import MicroAstraFoundation
final class FoundationTests: XCTestCase {
    func testABIVersion() { XCTAssertEqual(EngineBridge.abiVersion, 1) }
    func testCapabilities() { XCTAssertEqual(EngineBridge.capabilityFlags, 7) }
    func testRestrictedReferenceOperation() { XCTAssertTrue(EngineBridge.referenceComparisonAvailable) }
}
