import XCTest
import MicroAstraFoundation
final class FoundationTests: XCTestCase {
    func testABIVersion() { XCTAssertEqual(EngineBridge.abiVersion, 1) }
    // Summary, GRAY8, CPU, registration, aligned stack, burst stack, scale calibration, focus stack, object count (core/include/microastra.h).
    func testCapabilities() { XCTAssertEqual(EngineBridge.capabilityFlags, 2047) }
    func testRestrictedReferenceOperation() { XCTAssertTrue(EngineBridge.referenceComparisonAvailable) }
    func testEngineRejectsInvalidInput() {
        XCTAssertEqual(EngineBridge.register(reference: [1, 2], moving: [1, 2], width: 1, height: 2, radius: 1).status, EngineBridge.invalidArgument)
        XCTAssertEqual(EngineBridge.alignedStack([[0]], width: 1, height: 1, radius: 1).status, EngineBridge.invalidArgument)
        let flat = [UInt8](repeating: 9, count: 144)
        XCTAssertEqual(EngineBridge.register(reference: flat, moving: flat, width: 12, height: 12, radius: 2).status, EngineBridge.ambiguous)
    }
}
