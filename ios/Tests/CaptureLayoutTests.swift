import XCTest
@testable import MicroAstraFoundation
/// Regression for the PR 17 audit: while a camera runs, preview and capture must be visible together without scrolling.
final class CaptureLayoutTests: XCTestCase {
    func testModeSwitchesAsSoonAsCameraStarts() {
        XCTAssertEqual(CaptureLayout.mode(active: false, starting: false), .browse)
        XCTAssertEqual(CaptureLayout.mode(active: false, starting: true), .camera)
        XCTAssertEqual(CaptureLayout.mode(active: true, starting: false), .camera)
    }
    func testPreviewAndShutterFitOnSupportedIPhones() {
        // Visible heights below the navigation bar: iPhone SE (3rd gen), iPhone 15, iPhone 15 Pro Max.
        // Banner heights: default text, largest standard size (banner is capped there in camera layout).
        for available in [559.0, 715.0, 788.0] {
            for banner in [64.0, 118.0, 150.0] {
                XCTAssertTrue(CaptureLayout.fitsWithoutScrolling(available: available, banner: banner), "\(available) \(banner)")
                let preview = CaptureLayout.previewHeight(available: available, banner: banner)
                XCTAssertGreaterThanOrEqual(preview, CaptureLayout.minimumPreview)
                XCTAssertEqual(banner + preview + CaptureLayout.bar + 2 * CaptureLayout.spacing, available, accuracy: 0.5)
            }
        }
    }
    func testShutterMeetsTouchTargetAndBarHoldsIt() {
        XCTAssertGreaterThanOrEqual(CaptureLayout.shutter, 44)
        XCTAssertGreaterThanOrEqual(CaptureLayout.bar, CaptureLayout.shutter)
    }
    func testTooSmallOrInvalidSpaceIsReportedNotHidden() {
        XCTAssertFalse(CaptureLayout.fitsWithoutScrolling(available: 300, banner: 120))
        XCTAssertFalse(CaptureLayout.fitsWithoutScrolling(available: .nan, banner: 60))
        XCTAssertEqual(CaptureLayout.previewHeight(available: -1, banner: 60), CaptureLayout.minimumPreview)
    }
}
