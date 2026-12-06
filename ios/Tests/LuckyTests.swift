import CryptoKit
import Foundation
import XCTest
@testable import MicroAstraFoundation

/// B26: runs shared/conformance/engine_lucky.json and lucky_logic.json, as Android LuckyConformanceTest does.
final class LuckyTests: XCTestCase {
    private func load(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/conformance").appendingPathComponent(name)
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    private func hex(_ s: String) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(s.count / 2)
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return out
    }

    private func num(_ v: Any?) -> Double { (v as! NSNumber).doubleValue }

    func testEngineLuckyFixture() throws {
        let f = try load("engine_lucky.json")
        let codes = f["status_codes"] as! [String: Int]
        for c in f["cases"] as! [[String: Any]] {
            let frames = (c["frames_hex"] as! [String]).map(hex)
            let r = LuckyBridge.stack(frames, width: c["width"] as! Int, height: c["height"] as! Int, keepPercent: c["keep_percent"] as! Int)
            let name = c["name"] as! String
            XCTAssertEqual(Int(r.status), codes[c["expected_status"] as! String], name)
            XCTAssertEqual(r.referenceFrame, c["expected_reference"] as! Int, name)
            XCTAssertEqual(Int(r.selectedMask), c["expected_selected_mask"] as! Int, name)
            XCTAssertEqual(Int(r.stackedMask), c["expected_stacked_mask"] as! Int, name)
            XCTAssertEqual(r.width, c["expected_width"] as! Int, name)
            XCTAssertEqual(r.height, c["expected_height"] as! Int, name)
            for i in frames.indices {
                XCTAssertEqual(r.sharpness[i], num((c["expected_sharpness"] as! [Any])[i]), accuracy: 2e-6, name)
                XCTAssertEqual(r.shifts[i], [(c["expected_dx"] as! [Int])[i], (c["expected_dy"] as! [Int])[i]], name)
            }
            if let expected = c["expected_pixels_sha256"] as? String {
                let digest = SHA256.hash(data: Data(r.pixels ?? [])).map { String(format: "%02x", $0) }.joined()
                XCTAssertEqual(digest, expected, name)
            } else {
                XCTAssertNil(r.pixels, name)
            }
        }
        let blank = [UInt8](repeating: 0, count: 160 * 160)
        XCTAssertEqual(LuckyBridge.stack([blank], width: 160, height: 160).status, EngineBridge.invalidArgument)
        XCTAssertEqual(LuckyBridge.stack([blank, blank], width: 160, height: 160, keepPercent: 5).status, EngineBridge.invalidArgument)
    }

    func testLuckyLogic() throws {
        let f = try load("lucky_logic.json")
        let m = f["mode"] as! [String: Any]
        let mode = CaptureMode.lucky
        XCTAssertEqual(mode.key, m["key"] as! String)
        XCTAssertEqual(mode.label, m["label"] as! String)
        XCTAssertEqual(mode.frames, m["frames"] as! Int)
        XCTAssertEqual(LuckyBridge.keepPercent, m["keep_percent"] as! Int)
        XCTAssertEqual(mode.operation, m["operation"] as! String)
        XCTAssertEqual(Provenance.limitationsText(mode), m["limitations"] as! String)
        XCTAssertTrue(mode.frames <= LuckyBridge.maxFrames && mode.frames <= ObservationStore.maxOriginals)
        for c in f["summary"] as! [[String: Any]] {
            XCTAssertEqual(LuckySummary.message(status: UInt32(c["status"] as! Int), frames: c["frames"] as! Int, selected: c["selected"] as! Int,
                                                stacked: c["stacked"] as! Int, referenceFrame: c["reference"] as! Int,
                                                noiseReference: num(c["noise_reference"]), noiseStack: num(c["noise_stack"]),
                                                width: c["width"] as! Int, height: c["height"] as! Int), c["expected"] as! String)
        }
        for c in f["record"] as! [[String: Any]] {
            let record = LuckyRecord(keepPercent: c["keep_percent"] as! Int, referenceFrame: c["reference"] as! Int, framesUsed: c["used"] as! [Int],
                                     noiseReference: num(c["noise_reference"]), noiseStack: num(c["noise_stack"]))
            XCTAssertEqual(record.json(), c["expected"] as! String)
            let p = ProvenanceInput(instrument: .telescope, createdMillis: 7, platform: "test", mode: mode, lens: "Rear lens", framesRequested: mode.frames,
                                    originals: [(bytes: 10, sha256: "ab")], engineAbi: 1, engineStatus: "OK", workingWidth: 1024, workingHeight: 768,
                                    shifts: [[0, 0]], failedFrame: nil, resultWidth: 920, resultHeight: 664, lucky: record)
            XCTAssertTrue(Provenance.json(p).hasSuffix(",\"lucky\":\(c["expected"] as! String)}"))
        }
    }
}
