import XCTest
@testable import MicroAstraFoundation
/// The camera switch fails closed: only the exact build-setting value "YES" enables it.
final class CaptureSwitchTests: XCTestCase {
    func testFailsClosed() {
        XCTAssertTrue(CaptureSwitch.enabled("YES"))
        for value: Any? in [nil, "NO", "", "yes", "1", "$(MA_CAPTURE_VALIDATION_ENABLED)", true, 1] {
            XCTAssertFalse(CaptureSwitch.enabled(value), "\(String(describing: value))")
        }
    }
    func testTestHostHasNoSwitch() { XCTAssertFalse(captureValidationEnabled) }
}
