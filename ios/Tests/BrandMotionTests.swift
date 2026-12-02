import XCTest
import MicroAstraFoundation

final class BrandMotionTests: XCTestCase {
    func testSystemReduceMotionIsFollowed() {
        XCTAssertTrue(MotionPolicy.reduced(system: true))
        XCTAssertFalse(MotionPolicy.reduced(system: false))
        XCTAssertEqual(MotionPolicy.transitionSeconds(system: true), 0)
        XCTAssertEqual(MotionPolicy.transitionSeconds(system: false), 0.42, accuracy: 1e-9)
    }

    func testLaunchStartsEmptyAndEndsComplete() {
        let start = LaunchTimeline.frame(elapsedMs: 0)
        XCTAssertEqual(start.cell, 0); XCTAssertEqual(start.near, 0); XCTAssertEqual(start.star, 0); XCTAssertEqual(start.wordmark, 0)
        let end = LaunchTimeline.complete
        XCTAssertEqual(end, LaunchFrame(cell: 1, near: 1, lens: 1, far: 1, star: 1, wordmark: 1))
        XCTAssertEqual(LaunchTimeline.frame(elapsedMs: 1e9), end)
        XCTAssertEqual(LaunchTimeline.frame(elapsedMs: -5), start)
        XCTAssertEqual(LaunchTimeline.frame(elapsedMs: .nan), start)
    }

    func testLaunchPhasesAreMonotonic() {
        var previous = LaunchTimeline.frame(elapsedMs: 0)
        for t in stride(from: 0.0, through: BrandMotion.launchTotalMs, by: 50) {
            let f = LaunchTimeline.frame(elapsedMs: t)
            XCTAssertTrue(f.cell >= previous.cell && f.near >= previous.near && f.lens >= previous.lens && f.far >= previous.far && f.star >= previous.star && f.wordmark >= previous.wordmark)
            previous = f
        }
    }

    func testLightReachesTheLensBeforeFocusing() {
        for t in stride(from: 0.0, through: BrandMotion.launchTotalMs, by: 25) {
            let f = LaunchTimeline.frame(elapsedMs: t)
            if f.far > 0 { XCTAssertGreaterThan(f.near, 0) }
            if f.star > 0 { XCTAssertGreaterThan(f.far, 0) }
        }
    }

    func testLensFacesMeetAtTheTips() {
        let off = BrandGeometry.lensRadius - BrandGeometry.lensHalfThickness
        XCTAssertEqual(BrandGeometry.lensRadius * BrandGeometry.lensRadius, off * off + BrandGeometry.lensHalfHeight * BrandGeometry.lensHalfHeight, accuracy: 1e-9)
        XCTAssertEqual(BrandGeometry.rayOffsets.count, 5)
    }
}
