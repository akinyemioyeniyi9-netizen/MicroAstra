import XCTest
import MicroAstraFoundation

final class BrandMotionTests: XCTestCase {
    func testSystemReduceMotionAlwaysWins() {
        XCTAssertTrue(MotionPolicy.reduced(system: true, inApp: false))
        XCTAssertTrue(MotionPolicy.reduced(system: false, inApp: true))
        XCTAssertFalse(MotionPolicy.reduced(system: false, inApp: false))
        XCTAssertEqual(MotionPolicy.transitionSeconds(system: true, inApp: false), 0)
        XCTAssertEqual(MotionPolicy.transitionSeconds(system: false, inApp: false), 0.42, accuracy: 1e-9)
    }

    func testLaunchStartsEmptyAndEndsComplete() {
        let start = LaunchTimeline.frame(elapsedMs: 0)
        XCTAssertEqual(start.aperture, 0); XCTAssertEqual(start.star, 0); XCTAssertEqual(start.wordmark, 0)
        let end = LaunchTimeline.complete
        XCTAssertEqual(end, LaunchFrame(aperture: 1, ticks: 1, star: 1, sweep: 1, wordmark: 1))
        XCTAssertEqual(LaunchTimeline.frame(elapsedMs: 1e9), end)
        XCTAssertEqual(LaunchTimeline.frame(elapsedMs: -5), start)
        XCTAssertEqual(LaunchTimeline.frame(elapsedMs: .nan), start)
    }

    func testLaunchPhasesAreMonotonic() {
        var previous = LaunchTimeline.frame(elapsedMs: 0)
        for t in stride(from: 0.0, through: BrandMotion.launchTotalMs, by: 50) {
            let f = LaunchTimeline.frame(elapsedMs: t)
            XCTAssertTrue(f.aperture >= previous.aperture && f.ticks >= previous.ticks && f.star >= previous.star && f.wordmark >= previous.wordmark)
            previous = f
        }
    }

    func testAndroidAndIOSShareGeometry() {
        XCTAssertEqual(BrandGeometry.tickAngles.count, BrandGeometry.tickLengths.count)
        XCTAssertEqual(BrandGeometry.microStart + 180, BrandGeometry.cosmicStart)
    }
}
