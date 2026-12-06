import CryptoKit
import Foundation
import XCTest
@testable import MicroAstraFoundation

/// B21: runs shared/conformance/engine_focus_stack.json and focus_video_logic.json, as Android
/// FocusStackConformanceTest does.
final class FocusStackTests: XCTestCase {
    private static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/conformance")

    private func load(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.directory.appendingPathComponent(name))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func num(_ v: Any?) -> Double { (v as! NSNumber).doubleValue }
    private func doubles(_ v: Any?) -> [Double] { (v as! [NSNumber]).map(\.doubleValue) }
    private func sha(_ b: [UInt8]) -> String { SHA256.hash(data: Data(b)).map { String(format: "%02x", $0) }.joined() }

    private static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(hex.count / 2)
        var i = hex.startIndex
        while i < hex.endIndex {
            let n = hex.index(i, offsetBy: 2)
            out.append(UInt8(hex[i..<n], radix: 16)!)
            i = n
        }
        return out
    }

    func testEngineFocusStackFixture() throws {
        for c in try load("engine_focus_stack.json")["cases"] as! [[String: Any]] {
            let frames = (c["frames_hex"] as! [String]).map(Self.bytes)
            let r = FocusStackBridge.stack(frames, width: c["width"] as! Int, height: c["height"] as! Int)
            XCTAssertEqual(r.status, EngineBridge.ok)
            XCTAssertEqual(r.width, c["expected_width"] as? Int)
            XCTAssertEqual(r.height, c["expected_height"] as? Int)
            XCTAssertEqual(r.referenceFrame, c["expected_reference_frame"] as? Int)
            XCTAssertEqual(r.shifts, c["expected_shifts"] as? [[Int]])
            XCTAssertEqual(r.undeterminedPixels, c["expected_undetermined"] as? Int)
            XCTAssertEqual(sha(r.pixels ?? []), c["expected_stack_sha256"] as? String)
            XCTAssertEqual(sha(r.index ?? []), c["expected_index_sha256"] as? String)
        }
        XCTAssertEqual(FocusStackBridge.stack([[0, 0, 0, 0], [0, 0, 0, 0]], width: 2, height: 2).status, EngineBridge.invalidArgument)
    }

    func testCaptureLogic() throws {
        let f = try load("focus_video_logic.json")
        for c in f["positions"] as! [[String: Any]] {
            XCTAssertEqual(FocusSweep.positions(start: num(c["start"]), end: num(c["end"]), count: c["count"] as! Int), doubles(c["expected"]))
        }
        for c in f["android_diopters"] as! [[String: Any]] {
            XCTAssertEqual(FocusSweep.androidDiopters(minimumFocus: num(c["minimum_focus"]), far: num(c["far"]), count: c["count"] as! Int),
                           doubles(c["expected"]))
        }
        for c in f["around"] as! [[String: Any]] {
            XCTAssertEqual(FocusSweep.around(centre: num(c["centre"]), nearest: num(c["nearest"]), farthest: num(c["farthest"]),
                                             halfWidth: num(c["half_width"]), count: c["count"] as! Int), doubles(c["expected"]))
        }
        for c in f["frames_used"] as! [[String: Any]] {
            let index = (c["index"] as! [Int]).map { UInt8($0) }
            XCTAssertEqual(FocusSummary.framesUsed(index, frameCount: c["frames"] as! Int), c["expected"] as! Int)
        }
        for c in f["summary"] as! [[String: Any]] {
            XCTAssertEqual(FocusSummary.message(frames: c["frames"] as! Int, used: c["used"] as! Int, undeterminedFraction: num(c["undetermined_fraction"]),
                                                width: c["width"] as! Int, height: c["height"] as! Int), c["expected"] as! String)
        }
        let modes = f["modes"] as! [String: Any]
        for i in [Instrument.microscope, .telescope] {
            XCTAssertEqual(CaptureMode.available(i).map(\.key), modes[i.rawValue] as! [String])
        }
        XCTAssertEqual(CaptureMode.focus.frames, modes["focus_frames"] as! Int)
        XCTAssertEqual(CaptureMode.stars.frames, modes["stars_frames"] as! Int)
        let p = f["focus_provenance"] as! [String: Any]
        let working = p["working"] as! [Int], result = p["result"] as! [Int]
        let input = ProvenanceInput(instrument: .microscope, createdMillis: (p["created_ms"] as! NSNumber).int64Value, platform: "test", mode: .focus,
                                    lens: p["lens"] as! String, framesRequested: CaptureMode.focus.frames,
                                    originals: [(bytes: p["original_bytes"] as! Int, sha256: p["original_sha256"] as! String)],
                                    engineAbi: p["engine_abi"] as? Int, engineStatus: "OK", workingWidth: working[0], workingHeight: working[1],
                                    shifts: p["shifts"] as? [[Int]], failedFrame: nil, resultWidth: result[0], resultHeight: result[1])
        XCTAssertEqual(Provenance.json(input), p["expected"] as! String)
        for c in f["video_allowed_seconds"] as! [[String: Any]] {
            XCTAssertEqual(VideoPolicy.allowedSeconds(bitsPerSecond: (c["bits_per_second"] as! NSNumber).int64Value,
                                                      freeBytes: (c["free_bytes"] as! NSNumber).int64Value), c["expected"] as? Int)
        }
        for c in f["video_estimated_bytes"] as! [[String: Any]] {
            XCTAssertEqual(VideoPolicy.estimatedBytes(bitsPerSecond: (c["bits_per_second"] as! NSNumber).int64Value,
                                                      seconds: c["seconds"] as! Int), (c["expected"] as! NSNumber).int64Value)
        }
    }
}
