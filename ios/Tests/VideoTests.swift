import Foundation
import XCTest
@testable import MicroAstraFoundation

/// B24: runs shared/conformance/video_logic.json, as Android VideoConformanceTest does, plus the video result-set store.
final class VideoTests: XCTestCase {
    private static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/conformance")

    private func load() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.directory.appendingPathComponent("video_logic.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func cases(_ f: [String: Any], _ key: String) -> [[String: Any]] { f[key] as! [[String: Any]] }
    private func i64(_ v: Any?) -> Int64 { (v as! NSNumber).int64Value }
    private func int(_ v: Any?) -> Int { (v as! NSNumber).intValue }

    func testBitRateAndSize() throws {
        let f = try load()
        for c in cases(f, "bits_per_second") {
            XCTAssertEqual(VideoPlan.bitsPerSecond(width: int(c["width"]), height: int(c["height"]), frameRate: int(c["frame_rate"])), i64(c["expected"]))
        }
        for c in cases(f, "choose") {
            let sizes = (c["sizes"] as! [[NSNumber]]).map { ($0[0].intValue, $0[1].intValue) }
            let got = VideoPlan.choose(sizes)
            if let e = c["expected"] as? [NSNumber] {
                XCTAssertEqual(got?.0, e[0].intValue); XCTAssertEqual(got?.1, e[1].intValue)
            } else { XCTAssertNil(got) }
        }
        for c in cases(f, "can_start") { XCTAssertEqual(VideoPlan.canStart(allowedSeconds: int(c["allowed_seconds"])), c["expected"] as! Bool) }
    }

    func testWording() throws {
        let f = try load()
        for c in cases(f, "clock") { XCTAssertEqual(VideoSummary.clock(i64(c["millis"])), c["expected"] as! String) }
        for c in cases(f, "megabytes") { XCTAssertEqual(VideoSummary.megabytes(i64(c["bytes"])), c["expected"] as! String) }
        for c in cases(f, "message") {
            XCTAssertEqual(VideoSummary.message(durationMillis: i64(c["duration_ms"]), bytes: i64(c["bytes"]), width: int(c["width"]), height: int(c["height"]),
                                                stop: VideoStop(rawValue: c["stop"] as! String)!, allowedSeconds: int(c["allowed_seconds"])), c["expected"] as! String)
        }
    }

    func testProvenance() throws {
        for c in cases(try load(), "provenance") {
            let json = VideoSummary.provenance(instrument: Instrument(rawValue: c["instrument"] as! String)!, createdMillis: i64(c["created_ms"]),
                                               platform: c["platform"] as! String, lens: c["lens"] as! String, fileName: c["file"] as! String, durationMillis: i64(c["duration_ms"]),
                                               bytes: i64(c["bytes"]), width: int(c["width"]), height: int(c["height"]), bitsPerSecond: i64(c["bits_per_second"]),
                                               allowedSeconds: int(c["allowed_seconds"]), stop: VideoStop(rawValue: c["stop"] as! String)!)
            XCTAssertEqual(json, c["expected"] as! String)
        }
    }

    func testMicroscopeOffersVideoTelescopeDoesNot() {
        XCTAssertTrue(CaptureMode.available(.microscope).contains(.video))
        XCTAssertFalse(CaptureMode.available(.telescope).contains(.video))
    }

    func testStoreCommitsListsAndDeletesAVideoSet() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ObservationStore(root: root)
        let pending = try store.beginVideo(instrument: .microscope, now: 42)
        try (Data([0, 0, 0, 16]) + Data("ftypisom".utf8) + Data(count: 4)).write(to: pending.file)
        let saved = try store.commitVideo(pending, provenanceJSON: "{\"format\":\"microastra.video.v1\"}")
        XCTAssertEqual(saved.video, saved.url)
        XCTAssertEqual(saved.url.lastPathComponent, "video.mov")
        XCTAssertEqual(try store.list().map(\.id), [saved.id])
        XCTAssertNotNil(saved.provenance)
        try store.delete(id: saved.id)
        XCTAssertTrue(try store.list().isEmpty)

        let empty = try store.beginVideo(instrument: .microscope, now: 43)
        XCTAssertThrowsError(try store.commitVideo(empty, provenanceJSON: "{}"))
        store.discardVideo(empty)
        let stale = try store.beginVideo(instrument: .microscope, now: 44)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stale.directory.path))
        _ = ObservationStore(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.directory.path))
    }
}
